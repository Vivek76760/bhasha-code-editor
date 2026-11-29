const readline = require('readline');

function add(total, number) {
  const sum = total + number;
  return sum;
}

console.log('JavaScript debug test');
const input = readline.createInterface({
  input: process.stdin,
  output: process.stdout,
});
input.question('Your name: ', (name) => {
  const numbers = [1, 2, 3];
  let total = 0;
  for (const number of numbers) {
    total = add(total, number);
  }
  console.log('Welcome, ' + name + '. Total is ' + total);
  input.close();
  process.stdin.destroy();
});
