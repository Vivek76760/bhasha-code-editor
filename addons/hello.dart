import 'dart:io';

void main() {
  print('Hello from Dart');
  stdout.write('Your name: ');
  final name = stdin.readLineSync();
  print('Welcome, $name');
}
