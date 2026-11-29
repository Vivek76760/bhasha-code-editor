import 'dart:io';

// Finds Ruby: D:\devtools first, then the PATH.
Future<String> findRuby() async {
  const usual = r'D:\devtools\ruby\bin\ruby.exe';
  return Platform.isWindows && File(usual).existsSync() ? usual : 'ruby';
}

// Written to a temporary file and run by Ruby. Uses only Ruby itself.
const String rubyHelper = r'''
# Bhasha Code Editor debug helper for Ruby.
require 'socket'
require 'json'

module BhashaDebug
  @link = TCPSocket.new('127.0.0.1', Integer(ENV.delete('BHASHA_DEBUG_PORT')))
  @link.set_encoding('UTF-8')
  @commands = Queue.new
  @breaks = {}
  @mode = :run
  @depth = 0

  def self.send_message(message)
    @link.write(JSON.generate(message) + "\n")
  rescue IOError, SystemCallError
    nil
  end

  def self.use_breaks(breaks)
    @breaks = {}
    (breaks || {}).each do |path, lines|
      @breaks[path.tr('\\', '/').downcase] = lines
    end
  end

  # Is this the person's own file?
  def self.own(path)
    return nil if path.start_with?('<') # Ruby's built-in code
    full = File.expand_path(path)
    full.downcase.start_with?(@home) ? full : nil
  end

  def self.windows_path(path)
    File::ALT_SEPARATOR ? path.tr('/', '\\') : path
  end

  def self.show(value)
    words = value.inspect.scrub.gsub(/\s+/, ' ')
    words.length > 120 ? words[0, 117] + '...' : words
  rescue StandardError
    '<cannot show>'
  end

  def self.pause(point, path, places)
    scope = point.binding
    variables = []
    scope.local_variables.each do |name|
      variables << [name.to_s, show(scope.local_variable_get(name))]
    end
    receiver = scope.receiver
    receiver.instance_variables.each do |name|
      variables << [name.to_s, show(receiver.instance_variable_get(name))]
    end
    stack = []
    places.each do |place|
      file = own(place.absolute_path || place.path)
      next if file.nil? || stack.length == 30
      line = stack.empty? ? point.lineno : place.lineno
      label = place.label.to_s.sub('<top (required)>', 'main')
      stack << { name: label, file: windows_path(file), line: line }
    end
    $stdout.flush
    send_message(event: 'paused', file: windows_path(path),
                 line: point.lineno, variables: variables.first(100),
                 stack: stack)
    message = @commands.pop
    # Breakpoints may have been added or removed while paused.
    use_breaks(message['breaks'])
    @mode = { 'next' => :next, 'step' => :step, 'out' => :out }
            .fetch(message['cmd'], :run)
  end

  def self.line(point)
    return unless Thread.current == Thread.main
    path = own(point.path)
    return if path.nil?
    hit = (@breaks[path.downcase] || []).include?(point.lineno)
    return unless hit || @mode != :run

    places = caller_locations(1).drop_while { |p| p.path == __FILE__ }
    depth = places.length
    stop = hit || @mode == :step ||
           (@mode == :next && depth <= @depth) ||
           (@mode == :out && depth < @depth)
    return unless stop

    @depth = depth
    pause(point, path, places)
  end

  def self.start
    send_message(hello: ENV.delete('BHASHA_DEBUG_TOKEN'))
    first = JSON.parse(@link.gets)
    script = File.expand_path(first['script'].tr('\\', '/'))
    @home = File.join(File.dirname(script), '').downcase
    use_breaks(first['breaks'])
    @mode = :step if first['pause_first'] && @breaks.empty?
    # Runs beside the program, so Stop works while it is busy.
    Thread.new do
      begin
        while (words = @link.gets)
          message = JSON.parse(words)
          break if message['cmd'] == 'stop'
          @commands << message
        end
      rescue IOError, SystemCallError, JSON::ParserError
        nil
      end
      exit!(1)
    end
    [script, TracePoint.new(:line) { |point| line(point) }]
  end

  def self.finish(problem)
    words = problem ? 'Finished with errors' : 'Finished'
    $stdout.write("\n--- #{words} ---\n")
    $stdout.flush
    send_message(event: 'finished', error: problem)
  end
end

Encoding.default_external = Encoding::UTF_8
$stdin.set_encoding('UTF-8')
$stdout.sync = true
# One pipe for everything, so the end line stays at the end.
$stderr.reopen($stdout)
$stderr.sync = true

bhasha_script, bhasha_trace = BhashaDebug.start
Dir.chdir(ENV.delete('BHASHA_CWD') || File.dirname(bhasha_script))
$0 = bhasha_script
ARGV.clear
bhasha_problem = nil
begin
  bhasha_trace.enable
  load bhasha_script
rescue SystemExit => e
  bhasha_problem = "the program ended with code #{e.status}" unless e.success?
rescue SyntaxError => e
  $stderr.puts e.message
  bhasha_problem = 'the program has a writing mistake'
rescue Exception => e # rubocop:disable Lint/RescueException
  places = (e.backtrace || []).reject { |l| l.include?(__FILE__) }
  $stderr.puts "#{places.first}: #{e.message} (#{e.class})"
  places.drop(1).first(10).each { |l| $stderr.puts "  from #{l}" }
  bhasha_problem = "#{e.class}: #{e.message}"[0, 200]
ensure
  bhasha_trace.disable
end
BhashaDebug.finish(bhasha_problem)
exit!(0)
''';
