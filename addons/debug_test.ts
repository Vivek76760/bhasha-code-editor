import * as readline from 'node:readline';

function add(total: number, number: number): number {
  const sum: number = total + number;
  return sum;
}

console.log('TypeScript debug test');
const input = readline.createInterface({
  input: process.stdin,
  output: process.stdout,
});
input.question('Your name: ', (name: string) => {
  const numbers: number[] = [1, 2, 3];
  let total = 0;
  for (const number of numbers) {
    total = add(total, number);
  }
  console.log('Welcome, ' + name + '. Total is ' + total);
  input.close();
  process.stdin.destroy();
});
