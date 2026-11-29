def add(total, number)
  sum = total + number
  return sum
end

puts "Ruby debug test"
print "Your name: "
name = gets.to_s.strip
numbers = [1, 2, 3]
total = 0
numbers.each do |number|
  total = add(total, number)
end
puts "Welcome, #{name}. Total is #{total}"
