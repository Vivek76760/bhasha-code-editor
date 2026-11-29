import 'dart:io';

int add(int total, int number) {
  final sum = total + number;
  return sum;
}

void main() {
  print('Dart debug test');
  stdout.write('Your name: ');
  final name = stdin.readLineSync();
  final numbers = [1, 2, 3];
  var total = 0;
  for (final number in numbers) {
    total = add(total, number);
  }
  print('Welcome, $name. Total is $total');
}
