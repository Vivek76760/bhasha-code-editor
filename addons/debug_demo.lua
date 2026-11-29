local function add(total, number)
  local sum = total + number
  return sum
end

print("Lua debug test")
io.write("Your name: ")
local name = io.read("l")
local numbers = {1, 2, 3}
local total = 0
for _, number in ipairs(numbers) do
  total = add(total, number)
end
print("Welcome, " .. name .. ". Total is " .. total)
