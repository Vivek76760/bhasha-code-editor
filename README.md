# Bhasha Code Editor (भाषा)

A light code editor and terminal for Windows, made for old laptops.
Write Python programs in 16 Indian languages, and type terminal commands in Hindi.

It is not a full replacement for VS Code. It covers the basic daily work
with much less on screen. VS Code extensions do not work in it.

Tested so far on one laptop only: Windows 10, i5 (2nd generation), 8 GB RAM.
On that laptop, one reading showed about **121 MB** of memory for this editor
and about **1.3 GB** for the author's VS Code setup, which had extensions
doing extra work. It was not measured while debugging.

Built with the help of Claude Sonnet 5.5.

## What it can do

- Explorer with This PC, drives and folders
- Open, edit and save files
- Terminals: PowerShell, CMD, WSL and Git Bash (WSL and Git Bash must be installed)
- Run (▶), Debug and Stop for 14 programming languages
- Output tab that shows Indian letters properly and takes your typed answers
- Breakpoints, step by step running and variable values
- Push to GitHub button
- File tabs, line numbers, code colouring and word suggestions
- Find and replace, and search across all files
- Red underlines on lines with errors
- Git panel: changes, commit, pull, push and history
- Add-ons that can be installed and deleted, several at once
- Run other languages through add-ons

## What you need

- Windows 10 or 11, 64-bit
- Python, added to PATH (to run Python and `.bpy` programs)
- The tools of any other language you want to use (see Debugging)
- Git (to push to GitHub)
- Microsoft Visual C++ Redistributable (x64), if the app does not start

## Add-ons

The add-on files are in the `addons` folder.

1. Click the puzzle icon (Extensions).
2. Click install from file.
3. Choose a `.json` file.

| File | What it adds |
|---|---|
| `python_snippets.json` | Ready-made Python code |
| `hindi_commands.json` | Terminal commands in Hindi |
| `hindi_python.json` | Python words in Hindi |
| `indian_languages.json` | Python words in 16 Indian languages |
| `run_dart.json` | Run `.dart` files (needs Dart) |
| `run_javascript.json` | Run `.js` files (needs Node.js) |

To keep the editor light, VS Code style extensions are not built in. You
can add and delete these small add-ons as you need them.

## Error underlines

A file is checked when you open it and when you save it (Ctrl+S). Dart, C#
and Kotlin are checked only on save, because they take longer. The check
uses the language's own tool, which closes afterwards. The file is not run.
Click an error below the file to go to its line.

For Python, JavaScript, TypeScript, Ruby, PHP and Lua only writing mistakes
(syntax errors) are found, not mistakes such as a wrong name. For the other
languages the compiler's errors are shown. Only the opened file is marked,
warnings are not shown, and lines are not checked while you type.

## Run other languages

An add-on can say how to run a kind of file:

```
{
  "name": "Run JavaScript",
  "runners": [ { "extension": "js", "run": "node {file}" } ]
}
```

The program must already be on your computer. The app shows the command and
asks before the first run. Debugging is described below.

## Debugging

Click a line number to add a breakpoint, then press F5.

| Language | Needs on your computer |
|---|---|
| Python | Python |
| JavaScript (`.js`, `.mjs`, `.cjs`) | Node.js |
| TypeScript (`.ts`, `.mts`, `.cts`) | Node.js 24 or newer |
| Go (`.go`) | Go and Delve (`dlv`) |
| Rust (`.rs`) | Rust with the `x86_64-pc-windows-gnu` target, plus GCC and GDB |
| C# (`.cs`) | .NET SDK and netcoredbg |
| Dart (`.dart`) | Dart SDK (comes with Flutter) |
| Java (`.java`) | Java JDK 17 or newer |
| C and C++ (`.c`, `.cpp`, `.cc`, `.cxx`) | GCC and GDB (with Python), for example WinLibs |
| Kotlin (`.kt`) | Kotlin compiler and Java JDK 17 or newer |
| Ruby (`.rb`) | Ruby |
| PHP (`.php`) | PHP with Xdebug 3 |
| Lua (`.lua`) | Lua 5.4 or newer |

The app downloads nothing. For C and C++ it looks for `gdb` on the PATH,
then in `D:\devtools\mingw64\bin`. Only the opened file is compiled.
For Go it looks for `dlv` on the PATH, then in `D:\devtools\gopath\bin`,
and for `go` in `D:\devtools\go\bin`. The first Go build can be slow.
For Rust run once: `rustup target add x86_64-pc-windows-gnu`. Only the
opened `.rs` file is built (edition 2024); Cargo projects are not supported.
For C# it uses `D:\devtools\dotnet` and `D:\devtools\netcoredbg`. Only the
opened `.cs` file is built; project files and packages are not used.
For Kotlin, Ruby, PHP and Lua it looks in `D:\devtools` (`kotlinc`, `ruby`,
`php`, `lua`) and then on the PATH. Only the opened `.kt` file is built.
In Lua, code inside coroutines does not pause.
Flutter apps cannot be debugged yet.
TypeScript types are removed, not checked. `enum`, `namespace` with code,
constructor parameter properties and `.tsx` files do not work.
A JavaScript program that reads typed input may keep running after
its last line; press Stop, or end it with `process.stdin.destroy()`.
Go files whose names end in `_test.go` cannot be debugged yet.

## Commands in Hindi

After installing Hindi Commands, a box appears under the terminal.
Type in Devanagari or English letters, for example `folder banao test`.
The app shows the real command first. Nothing runs until you press **Run**.
Press **?** to see all commands.

## Programs in your language

Save the file with the ending `.bpy`, install a language add-on, then click ▶.

Hindi:

```
आयात math

अगर 5 > 3:
    दिखाओ(math.sqrt(16))
```

Odia:

```
ପ୍ରତି i ଭିତରେ ସୀମା(3):
    ଦେଖାଅ(i)
```

Longer examples are in the `addons` folder: `sample.bpy` (Hindi) and one
`..._long.bpy` file for each of the 16 languages, such as `odia_long.bpy`.
Open them with **File → Open File**.

The 16 languages:

| Language | In its own script |
|---|---|
| Hindi | हिन्दी |
| Marathi | मराठी |
| Nepali | नेपाली |
| Sanskrit | संस्कृतम् |
| Maithili | मैथिली |
| Konkani | कोंकणी |
| Bengali | বাংলা |
| Assamese | অসমীয়া |
| Odia | ଓଡ଼ିଆ |
| Telugu | తెలుగు |
| Tamil | தமிழ் |
| Kannada | ಕನ್ನಡ |
| Malayalam | മലയാളം |
| Gujarati | ગુજરાતી |
| Punjabi | ਪੰਜਾਬੀ |
| Urdu | اردو |

The Hindi, Odia and Telugu examples have been checked by people who know
these languages. The other languages are drafts. Corrections are welcome.

Not yet included: Bodo, Dogri, Kashmiri, Manipuri, Santali and Sindhi.

## Push to GitHub

The folder must already be a Git project with a GitHub address.
Sign in is done by Git itself. The app does not store your password or token.
Check the list of changed files before you press **Push**.

## Known limits

- Indian letters can look broken in the terminal tabs. Use the Output tab.
- Terminal tabs may not work inside folders with non-English names.
- Word suggestions are simple.
- Errors are shown after saving, not while typing.
- Error messages from Python are in English.
- Files larger than 300 KB do not open.
- A `.bpy` file cannot import another `.bpy` file.
- Opening or saving a file runs that language's tool to check it. Open only
  files and folders you trust.
- Right-to-left writing (Urdu) is not tested.

## Build from source

There is no ready-made installer yet. Building needs Flutter (tested with
3.41.7) and Visual Studio Build Tools (C++). If Flutter asks, turn on
Windows Developer Mode.

```
flutter pub get
flutter build windows --release
```

The app is created in `build\windows\x64\runner\Release`.
Copy that whole folder, not only the `.exe` file.

## Licence

Copyright 2026 Vivek M.
Released under the Apache License 2.0. See [LICENSE](LICENSE).
