import 'dart:io';

// Finds the Kotlin compiler's folder: D:\devtools, then the PATH.
Future<String?> findKotlin() async {
  const usual = r'D:\devtools\kotlinc';
  if (Platform.isWindows && File('$usual\\lib\\kotlin-compiler.jar').existsSync()) {
    return usual;
  }
  try {
    final result =
        await Process.run(Platform.isWindows ? 'where' : 'which', ['kotlinc']);
    final first = '${result.stdout}'.split('\n').first.trim();
    if (first.isNotEmpty) return File(first).parent.parent.path;
  } on ProcessException {
    // Not found.
  }
  return null;
}

// Written to a temporary file and run by Java (no extra downloads).
// It debugs Kotlin too, once the Kotlin compiler has built the file.
const String javaHelper = r'''
// Bhasha Code Editor debug helper for Java. Uses only the JDK's own JDI.
import com.sun.jdi.*;
import com.sun.jdi.connect.AttachingConnector;
import com.sun.jdi.connect.Connector;
import com.sun.jdi.event.*;
import com.sun.jdi.request.*;
import java.io.*;
import java.net.Socket;
import java.net.URL;
import java.net.URLClassLoader;
import java.nio.charset.StandardCharsets;
import java.nio.file.*;
import java.util.*;
import java.util.concurrent.LinkedBlockingQueue;
import java.util.stream.Stream;
import javax.tools.JavaCompiler;
import javax.tools.ToolProvider;

public class BhashaDebug {
    static BufferedReader incoming;
    static OutputStream outgoing;
    static final LinkedBlockingQueue<Map<String, Object>> commands =
            new LinkedBlockingQueue<>();
    static volatile Process target;
    static Path script;
    static VirtualMachine vm;
    // File name -> line numbers with a breakpoint.
    static final Map<String, Set<Integer>> wanted = new HashMap<>();

    public static void main(String[] args) throws Exception {
        Socket link = new Socket("127.0.0.1",
                Integer.parseInt(System.getenv("BHASHA_DEBUG_PORT")));
        incoming = new BufferedReader(new InputStreamReader(
                link.getInputStream(), StandardCharsets.UTF_8));
        outgoing = link.getOutputStream();
        send(map("hello", System.getenv("BHASHA_DEBUG_TOKEN")));
        // One pipe for everything, so the end line stays at the end.
        System.setErr(System.out);
        Map<String, Object> start = object(parse(incoming.readLine()));
        script = Paths.get((String) start.get("script")).toAbsolutePath();
        useBreaks(start.get("breaks"));
        boolean pauseFirst = !Boolean.FALSE.equals(start.get("pause_first"));

        Thread listener = new Thread(BhashaDebug::listen);
        listener.setDaemon(true);
        listener.start();

        String problem = null;
        Path classes = Files.createTempDirectory("bhasha_java_");
        try {
            problem = run(classes, pauseFirst);
        } catch (Throwable e) {
            System.out.println("Debugger problem: " + e);
            problem = e.toString();
        } finally {
            if (target != null) target.destroyForcibly();
            remove(classes);
        }
        System.out.println(problem == null
                ? "\n--- Finished ---" : "\n--- Finished with errors ---");
        System.out.flush();
        send(map("event", "finished", "error", problem));
        System.exit(0);
    }

    static boolean kotlin() {
        return script.toString().toLowerCase().endsWith(".kt");
    }

    static String stdlib() {
        return Paths.get(System.getenv("BHASHA_KOTLIN"), "lib",
                "kotlin-stdlib.jar").toString();
    }

    static String javaProgram() {
        return Paths.get(System.getProperty("java.home"), "bin", "java")
                .toString();
    }

    static boolean buildKotlin(Path classes) throws Exception {
        System.out.println("Building Kotlin... (this can take a while)");
        String home = System.getenv("BHASHA_KOTLIN");
        ProcessBuilder builder = new ProcessBuilder(javaProgram(),
                "-cp", Paths.get(home, "lib", "kotlin-preloader.jar")
                        .toString(),
                "org.jetbrains.kotlin.preloading.Preloader",
                "-cp", Paths.get(home, "lib", "kotlin-compiler.jar")
                        .toString(),
                "org.jetbrains.kotlin.cli.jvm.K2JVMCompiler",
                "-kotlin-home", home,
                "-d", classes.toString(), script.toString());
        builder.redirectErrorStream(true);
        target = builder.start();
        target.getOutputStream().close();
        pump(target.getInputStream(), System.out).join();
        return target.waitFor() == 0;
    }

    static String run(Path classes, boolean pauseFirst) throws Exception {
        String classPath = classes.toString();
        if (kotlin()) {
            if (!buildKotlin(classes)) return "the program did not compile";
            classPath += File.pathSeparator + stdlib();
        } else {
            JavaCompiler compiler = ToolProvider.getSystemJavaCompiler();
            if (compiler == null) {
                System.out.println("A Java JDK is needed (not only a JRE).");
                return "no Java compiler";
            }
            int bad = compiler.run(null, null, null, "-g", "-encoding",
                    "utf-8", "-d", classes.toString(),
                    "-sourcepath", script.getParent().toString(),
                    script.toString());
            if (bad != 0) return "the program did not compile";
        }
        String mainClass = findMain(classes);
        if (mainClass == null) {
            System.out.println("No main method was found in this file.");
            return "no main method";
        }

        ProcessBuilder builder = new ProcessBuilder(javaProgram(),
                "-agentlib:jdwp=transport=dt_socket,server=y,suspend=y,"
                        + "address=127.0.0.1:0",
                "-Dfile.encoding=UTF-8", "-Dstdout.encoding=UTF-8",
                "-Dstderr.encoding=UTF-8", "-Dstdin.encoding=UTF-8",
                "-cp", classPath, mainClass);
        String folder = System.getenv("BHASHA_CWD");
        builder.directory(folder != null ? Paths.get(folder).toFile()
                : script.getParent().toFile());
        target = builder.start();

        // The first line tells which port the program is waiting on.
        InputStream output = target.getInputStream();
        ByteArrayOutputStream first = new ByteArrayOutputStream();
        int next;
        while ((next = output.read()) >= 0 && next != '\n') first.write(next);
        String words = first.toString(StandardCharsets.UTF_8).trim();
        int colon = words.lastIndexOf(':');
        if (!words.startsWith("Listening for transport") || colon < 0) {
            System.out.println(words);
            return "Java did not start";
        }
        String port = words.substring(colon + 1).trim();
        Thread shown = pump(output, System.out);
        Thread errors = pump(target.getErrorStream(), System.out);
        Thread typed = new Thread(() -> {
            try {
                byte[] buffer = new byte[1024];
                int count;
                while ((count = System.in.read(buffer)) >= 0) {
                    target.getOutputStream().write(buffer, 0, count);
                    target.getOutputStream().flush();
                }
            } catch (IOException ignored) {
            }
        });
        typed.setDaemon(true);
        typed.start();

        vm = attach(port);
        ClassPrepareRequest prepare =
                vm.eventRequestManager().createClassPrepareRequest();
        for (String skip : SKIP) prepare.addClassExclusionFilter(skip);
        prepare.setSuspendPolicy(EventRequest.SUSPEND_ALL);
        prepare.enable();

        boolean stopAtStart = pauseFirst && wanted.isEmpty();
        BreakpointRequest atStart = null;
        try {
            while (true) {
                EventSet set = vm.eventQueue().remove();
                ThreadReference paused = null;
                for (Event event : set) {
                    if (event instanceof VMDisconnectEvent) {
                        return ended(shown, errors);
                    } else if (event instanceof ClassPrepareEvent) {
                        ReferenceType type =
                                ((ClassPrepareEvent) event).referenceType();
                        setBreaks(type);
                        if (stopAtStart && type.name().equals(mainClass)) {
                            for (Method method : type.methodsByName("main")) {
                                if (method.location() == null || method.isSynthetic()) {
                                    continue;
                                }
                                atStart = vm.eventRequestManager()
                                        .createBreakpointRequest(
                                                method.location());
                                atStart.enable();
                                break;
                            }
                        }
                    } else if ((event instanceof BreakpointEvent
                            || event instanceof StepEvent)
                            && visible(((LocatableEvent) event).location())) {
                        paused = ((LocatableEvent) event).thread();
                    }
                }
                if (paused != null) {
                    if (atStart != null) {
                        vm.eventRequestManager().deleteEventRequest(atStart);
                        atStart = null;
                        stopAtStart = false;
                    }
                    pause(paused);
                }
                set.resume();
            }
        } catch (VMDisconnectedException e) {
            return ended(shown, errors);
        }
    }

    static final String[] SKIP = {
        "java.*", "javax.*", "jdk.*", "sun.*", "com.sun.*",
        "kotlin.*", "kotlinx.*"
    };

    // Code the compiler added by itself has no line to show.
    static boolean visible(Location place) {
        return !place.method().isSynthetic() && place.lineNumber() > 0;
    }

    static String ended(Thread shown, Thread errors) throws Exception {
        int code = target.waitFor();
        shown.join(2000);
        errors.join(2000);
        return code == 0 ? null : "the program ended with code " + code;
    }

    static VirtualMachine attach(String port) throws Exception {
        for (AttachingConnector connector
                : Bootstrap.virtualMachineManager().attachingConnectors()) {
            if (!connector.name().equals("com.sun.jdi.SocketAttach")) continue;
            Map<String, Connector.Argument> arguments =
                    connector.defaultArguments();
            arguments.get("hostname").setValue("127.0.0.1");
            arguments.get("port").setValue(port);
            return connector.attach(arguments);
        }
        throw new IllegalStateException("No Java debug connector");
    }

    static Thread pump(InputStream from, PrintStream to) {
        Thread thread = new Thread(() -> {
            try {
                byte[] buffer = new byte[4096];
                int count;
                while ((count = from.read(buffer)) >= 0) {
                    to.write(buffer, 0, count);
                    to.flush();
                }
            } catch (IOException ignored) {
            }
        });
        thread.setDaemon(true);
        thread.start();
        return thread;
    }

    // The class named like the file, or any class here with a main method.
    static String findMain(Path classes) throws Exception {
        List<String> names = new ArrayList<>();
        try (Stream<Path> all = Files.walk(classes)) {
            all.filter(p -> p.toString().endsWith(".class")).forEach(p -> {
                String name = classes.relativize(p).toString()
                        .replace(File.separatorChar, '.');
                names.add(name.substring(0, name.length() - 6));
            });
        }
        String file = script.getFileName().toString();
        String name_ = file.substring(0, file.lastIndexOf('.'));
        // Kotlin calls the class for file "demo.kt" DemoKt.
        String stem = kotlin()
                ? Character.toUpperCase(name_.charAt(0)) + name_.substring(1)
                        + "Kt"
                : name_;
        Collections.sort(names);
        names.sort(Comparator.comparing(
                (String n) -> !(n.equals(stem) || n.endsWith("." + stem))));
        List<URL> places = new ArrayList<>();
        places.add(classes.toUri().toURL());
        if (kotlin()) places.add(Paths.get(stdlib()).toUri().toURL());
        try (URLClassLoader loader =
                new URLClassLoader(places.toArray(new URL[0]))) {
            for (String name : names) {
                try {
                    Class<?> type = Class.forName(name, false, loader);
                    type.getDeclaredMethod("main", String[].class);
                    return name;
                } catch (ReflectiveOperationException | LinkageError ignored) {
                }
            }
        }
        return null;
    }

    static void useBreaks(Object breaks) {
        wanted.clear();
        if (!(breaks instanceof Map)) return;
        for (Map.Entry<String, Object> entry : object(breaks).entrySet()) {
            Path path = Paths.get(entry.getKey());
            String lower = entry.getKey().toLowerCase();
            if (!lower.endsWith(".java") && !lower.endsWith(".kt")) continue;
            Set<Integer> lines = new HashSet<>();
            for (Object line : (List<?>) entry.getValue()) {
                lines.add(((Number) line).intValue());
            }
            if (!lines.isEmpty()) {
                wanted.put(path.getFileName().toString(), lines);
            }
        }
    }

    static boolean own(String name) {
        for (String skip : SKIP) {
            if (name.startsWith(skip.substring(0, skip.length() - 1))) {
                return false;
            }
        }
        return true;
    }

    static void setBreaks(ReferenceType type) {
        if (!own(type.name())) return;
        try {
            Set<Integer> lines = wanted.get(type.sourceName());
            if (lines == null) return;
            for (int line : lines) {
                List<Location> places = type.locationsOfLine(line);
                if (places.isEmpty()) continue;
                vm.eventRequestManager()
                        .createBreakpointRequest(places.get(0)).enable();
            }
        } catch (AbsentInformationException | ClassNotPreparedException e) {
            // No line numbers for this class.
        }
    }

    static String fileOf(Location place) {
        try {
            return script.getParent().resolve(place.sourcePath()).toString();
        } catch (AbsentInformationException e) {
            return script.toString();
        }
    }

    static void pause(ThreadReference thread) throws Exception {
        List<Object> stack = new ArrayList<>();
        List<Object> variables = new ArrayList<>();
        List<StackFrame> frames = thread.frames();
        for (StackFrame frame : frames) {
            Location place = frame.location();
            if (!own(place.declaringType().name()) || !visible(place)) {
                continue;
            }
            stack.add(map("name", place.method().name(),
                    "file", fileOf(place), "line", place.lineNumber()));
            if (stack.size() == 30) break;
        }
        StackFrame top = thread.frame(0);
        Location place = top.location();
        try {
            for (LocalVariable variable : top.visibleVariables()) {
                // Names with $ are the compiler's own.
                if (variable.name().contains("$")) continue;
                variables.add(Arrays.asList(variable.name(),
                        describe(top.getValue(variable), 0)));
            }
        } catch (AbsentInformationException ignored) {
        }
        ObjectReference self = top.thisObject();
        if (self != null) {
            for (Field field : self.referenceType().allFields()) {
                if (field.isStatic() || variables.size() >= 100) continue;
                variables.add(Arrays.asList("this." + field.name(),
                        describe(self.getValue(field), 0)));
            }
        }
        for (Field field : place.declaringType().fields()) {
            if (!field.isStatic() || field.isSynthetic()
                    || variables.size() >= 100) {
                continue;
            }
            variables.add(Arrays.asList(field.name(),
                    describe(place.declaringType().getValue(field), 0)));
        }
        System.out.flush();
        send(map("event", "paused", "file", fileOf(place),
                "line", place.lineNumber(), "variables", variables,
                "stack", stack));

        Map<String, Object> message = commands.take();
        // Breakpoints may have been added or removed while paused.
        useBreaks(message.get("breaks"));
        EventRequestManager requests = vm.eventRequestManager();
        requests.deleteAllBreakpoints();
        requests.deleteEventRequests(new ArrayList<>(requests.stepRequests()));
        for (ReferenceType type : vm.allClasses()) setBreaks(type);
        String action = (String) message.get("cmd");
        int depth = "next".equals(action) ? StepRequest.STEP_OVER
                : "step".equals(action) ? StepRequest.STEP_INTO
                : "out".equals(action) ? StepRequest.STEP_OUT : 0;
        if (depth == 0) return;
        StepRequest step = requests.createStepRequest(
                thread, StepRequest.STEP_LINE, depth);
        for (String skip : SKIP) step.addClassExclusionFilter(skip);
        step.addCountFilter(1);
        step.enable();
    }

    static String cut(String words) {
        return words.length() > 120 ? words.substring(0, 117) + "..." : words;
    }

    static String describe(Value value, int depth) {
        if (value == null) return "null";
        if (value instanceof StringReference) {
            return cut("\"" + ((StringReference) value).value() + "\"");
        }
        if (value instanceof PrimitiveValue) return value.toString();
        if (value instanceof ArrayReference) {
            ArrayReference array = (ArrayReference) value;
            return items(array, array.length(), depth);
        }
        ObjectReference object = (ObjectReference) value;
        ReferenceType type = object.referenceType();
        String name = type.name();
        // Numbers and lists are shown by what they hold.
        if (name.startsWith("java.lang.")) {
            Field held = type.fieldByName("value");
            if (held != null) return describe(object.getValue(held), depth);
        }
        // Kotlin's listOf makes this kind of list.
        if (name.equals("java.util.Arrays$ArrayList")) {
            ArrayReference data = (ArrayReference)
                    object.getValue(type.fieldByName("a"));
            return items(data, data.length(), depth);
        }
        if (name.equals("java.util.ArrayList")) {
            Value data = object.getValue(type.fieldByName("elementData"));
            Value size = object.getValue(type.fieldByName("size"));
            return items((ArrayReference) data,
                    ((IntegerValue) size).value(), depth);
        }
        return name.substring(name.lastIndexOf('.') + 1) + " object";
    }

    static String items(ArrayReference array, int length, int depth) {
        if (depth > 1) return "[...]";
        StringJoiner joined = new StringJoiner(", ", "[", "]");
        for (int i = 0; i < Math.min(length, 20); i++) {
            joined.add(describe(array.getValue(i), depth + 1));
        }
        if (length > 20) joined.add("...");
        return cut(joined.toString());
    }

    // Runs beside the program, so Stop works while it is busy.
    static void listen() {
        try {
            String line;
            while ((line = incoming.readLine()) != null) {
                Map<String, Object> message = object(parse(line));
                if ("stop".equals(message.get("cmd"))) break;
                commands.add(message);
            }
        } catch (IOException ignored) {
        }
        Process running = target;
        if (running != null) running.destroyForcibly();
        System.exit(1);
    }

    static void remove(Path folder) {
        try (Stream<Path> all = Files.walk(folder)) {
            all.sorted(Comparator.reverseOrder())
                    .forEach(p -> p.toFile().delete());
        } catch (IOException ignored) {
        }
    }

    // Small JSON writer and reader, so nothing has to be downloaded.
    static Map<String, Object> map(Object... pairs) {
        Map<String, Object> result = new LinkedHashMap<>();
        for (int i = 0; i < pairs.length; i += 2) {
            result.put((String) pairs[i], pairs[i + 1]);
        }
        return result;
    }

    @SuppressWarnings("unchecked")
    static Map<String, Object> object(Object value) {
        return (Map<String, Object>) value;
    }

    static synchronized void send(Map<String, Object> message) {
        try {
            StringBuilder text = new StringBuilder();
            write(text, message);
            text.append('\n');
            outgoing.write(text.toString().getBytes(StandardCharsets.UTF_8));
            outgoing.flush();
        } catch (IOException ignored) {
        }
    }

    static void write(StringBuilder to, Object value) {
        if (value == null) {
            to.append("null");
        } else if (value instanceof Number || value instanceof Boolean) {
            to.append(value);
        } else if (value instanceof Map) {
            to.append('{');
            String between = "";
            for (Map.Entry<?, ?> entry : ((Map<?, ?>) value).entrySet()) {
                to.append(between);
                write(to, entry.getKey());
                to.append(':');
                write(to, entry.getValue());
                between = ",";
            }
            to.append('}');
        } else if (value instanceof List) {
            to.append('[');
            String between = "";
            for (Object item : (List<?>) value) {
                to.append(between);
                write(to, item);
                between = ",";
            }
            to.append(']');
        } else {
            to.append('"');
            for (char c : value.toString().toCharArray()) {
                if (c == '"' || c == '\\') {
                    to.append('\\').append(c);
                } else if (c < 32) {
                    to.append(String.format("\\u%04x", (int) c));
                } else {
                    to.append(c);
                }
            }
            to.append('"');
        }
    }

    static int at;
    static String source;

    static synchronized Object parse(String text) {
        source = text;
        at = 0;
        return value();
    }

    static char peek() {
        while (Character.isWhitespace(source.charAt(at))) at++;
        return source.charAt(at);
    }

    static Object value() {
        char c = peek();
        if (c == '{') {
            at++;
            Map<String, Object> result = new LinkedHashMap<>();
            while (peek() != '}') {
                String key = (String) value();
                peek();
                at++; // :
                result.put(key, value());
                if (peek() == ',') at++;
            }
            at++;
            return result;
        }
        if (c == '[') {
            at++;
            List<Object> result = new ArrayList<>();
            while (peek() != ']') {
                result.add(value());
                if (peek() == ',') at++;
            }
            at++;
            return result;
        }
        if (c == '"') {
            at++;
            StringBuilder result = new StringBuilder();
            while (source.charAt(at) != '"') {
                char next = source.charAt(at++);
                if (next != '\\') {
                    result.append(next);
                    continue;
                }
                char code = source.charAt(at++);
                if (code == 'u') {
                    result.append((char) Integer.parseInt(
                            source.substring(at, at + 4), 16));
                    at += 4;
                } else {
                    int known = "bfnrt".indexOf(code);
                    result.append(known < 0
                            ? code : "\b\f\n\r\t".charAt(known));
                }
            }
            at++;
            return result.toString();
        }
        int from = at;
        while (at < source.length() && ",]} ".indexOf(source.charAt(at)) < 0) {
            at++;
        }
        String word = source.substring(from, at);
        if (word.equals("null")) return null;
        if (word.equals("true")) return Boolean.TRUE;
        if (word.equals("false")) return Boolean.FALSE;
        return Double.valueOf(word);
    }
}
''';
