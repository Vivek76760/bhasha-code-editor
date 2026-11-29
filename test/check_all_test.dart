// Checks the error finder in every language at once.
// Run:  flutter test test\check_all_test.dart
//
// For each language there is a wrong program (the mistake's line must be
// found) and a correct one (nothing must be found).

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lite_editor/checker.dart';

class Sample {
  const Sample(this.language, this.file, this.line, this.wrong, this.right);
  final String language;
  final String file;
  // The line with the mistake.
  final int line;
  final String wrong;
  final String right;
}

const List<Sample> samples = [
  Sample('Python', 'sample.py', 2, '''
x = 1
if x
    pass
''', '''
x = 1
if x:
    print(x)
'''),
  Sample('JavaScript', 'sample.js', 2, '''
const a = 1;
let b = ;
''', '''
const a = 1;
console.log(a);
'''),
  Sample('TypeScript', 'sample.ts', 2, '''
const a: number = 1;
let = ;
''', '''
const a: number = 1;
console.log(a);
'''),
  Sample('Dart', 'sample.dart', 2, '''
void main() {
  int a = b;
  print(a);
}
''', '''
void main() {
  int a = 1;
  print(a);
}
'''),
  Sample('Java', 'Sample.java', 3, '''
public class Sample {
  public static void main(String[] args) {
    int a = b;
  }
}
''', '''
public class Sample {
  public static void main(String[] args) {
    System.out.println(1);
  }
}
'''),
  Sample('Kotlin', 'sample.kt', 2, '''
fun main() {
    val a: Int = "x"
    println(a)
}
''', '''
fun main() {
    val a: Int = 1
    println(a)
}
'''),
  Sample('C', 'sample.c', 2, '''
int main(void) {
  int a = b;
  return a;
}
''', '''
int main(void) {
  int a = 0;
  return a;
}
'''),
  Sample('C++', 'sample.cpp', 2, '''
int main() {
  int a = b;
  return a;
}
''', '''
int main() {
  auto a = 0;
  return a;
}
'''),
  Sample('Go', 'sample.go', 4, '''
package main

func main() {
	x := y
	_ = x
}
''', '''
package main

func main() {
	x := 1
	_ = x
}
'''),
  Sample('Rust', 'sample.rs', 2, '''
fn main() {
    let a: i32 = "x";
}
''', '''
fn main() {
    let a: i32 = 1;
    println!("{a}");
}
'''),
  Sample('C#', 'sample.cs', 2, '''
using System;
int a = b;
Console.WriteLine(a);
''', '''
using System;
int a = 1;
Console.WriteLine(a);
'''),
  Sample('Ruby', 'sample.rb', 2, '''
puts 1
x = = 2
''', '''
puts 1
x = 2
puts x
'''),
  Sample('PHP', 'sample.php', 2, r'''
<?php
$a = ;
''', r'''
<?php
$a = 1;
echo $a;
'''),
  Sample('Lua', 'sample.lua', 2, '''
local a = 1
local = 2
''', '''
local a = 1
print(a)
'''),
];

String describe(CheckResult result) {
  final note = result.note;
  if (note != null) return note;
  if (result.problems.isEmpty) return 'no errors found';
  return result.problems
      .map((one) => 'line ${one.line}: ${one.message}')
      .join(' | ');
}

void main() {
  test('error finder in every language', () async {
    final report = <String>[];
    var passed = 0;

    void say(String words) {
      report.add(words);
      // ignore: avoid_print
      print(words);
    }

    for (final sample in samples) {
      final folder = Directory.systemTemp.createTempSync('bhasha_all_');
      for (final wrong in [true, false]) {
        final file = File('${folder.path}\\${sample.file}')
          ..writeAsStringSync(wrong ? sample.wrong : sample.right);
        final watch = Stopwatch()..start();
        final result = await checkFile(file.path);
        final good = result.note == null &&
            (wrong
                ? result.problems.any((one) => one.line == sample.line)
                : result.problems.isEmpty);
        if (good) passed++;
        say('${good ? 'PASS' : 'FAIL'}  ${sample.language.padRight(11)}'
            '${wrong ? 'wrong program' : 'right program'}  '
            '${watch.elapsed.inSeconds}s');
        if (!good) {
          say('      expected '
              '${wrong ? 'an error on line ${sample.line}' : 'no errors'}, '
              'got: ${describe(result)}');
        }
      }
      try {
        folder.deleteSync(recursive: true);
      } on FileSystemException {
        // Windows will clear it with other temporary files.
      }
    }
    say('$passed of ${samples.length * 2} passed');

    Directory('build').createSync();
    File('build\\check_results.txt').writeAsStringSync(report.join('\n'));
  }, timeout: Timeout.none);
}
