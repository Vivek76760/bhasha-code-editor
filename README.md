<p align="center">
  <img src="docs/banner.svg" alt="Bhasha Code Editor (भाषा)" width="100%">
</p>

<h1 align="center">Bhasha Code Editor (भाषा)</h1>

<p align="center">
  <a href="https://github.com/Vivek76760/bhasha-code-editor/releases/latest"><img src="https://img.shields.io/badge/Download-BhashaSetup.exe-2ee59d?style=for-the-badge&logo=windows&logoColor=white" alt="Download BhashaSetup.exe"></a>
</p>

<p align="center">
  <img src="https://img.shields.io/badge/Windows-10%20%7C%2011-4da3ff" alt="Windows 10 and 11">
  <img src="https://img.shields.io/badge/Indian%20languages-16-ff9f43" alt="16 Indian languages">
  <img src="https://img.shields.io/badge/Computer%20languages-14-a66bff" alt="14 computer languages">
  <img src="https://img.shields.io/badge/Built%20with-Flutter-02569b" alt="Built with Flutter">
  <img src="https://img.shields.io/badge/Licence-Apache%202.0-ff6b9a" alt="Apache 2.0">
</p>

A light code editor and terminal for Windows, made for old laptops.
Write programs with code words in 16 Indian languages, and type terminal
commands in Hindi.

It covers daily coding work with much less on screen than VS Code. It does not
do everything VS Code does, and VS Code extensions do not work in it.

Tested so far on one laptop only: Windows 10, i5 (2nd generation), 8 GB RAM.

Built with the help of Claude Sonnet 5.5.

## <img src="docs/h-indian-languages-supported.svg" alt="🇮🇳 Indian languages supported" width="100%">

<p align="center">
  <img src="docs/indian-languages.svg" alt="16 Indian languages" width="100%">
</p>

**Hindi · Marathi · Nepali · Sanskrit · Maithili · Konkani · Bengali · Assamese ·
Odia · Telugu · Tamil · Kannada · Malayalam · Gujarati · Punjabi · Urdu**

The Hindi, Odia and Telugu examples have been checked by people who know these
languages. Other words are drafts, and corrections are welcome.

## <img src="docs/h-computer-languages-supported.svg" alt="💻 Computer languages supported" width="100%">

<p align="center">
  <img src="docs/computer-languages.svg" alt="14 computer languages, with their usual and Indian-word file endings" width="100%">
</p>

**Python · Rust · JavaScript · TypeScript · Dart · Java · Kotlin · Go · C · C++ ·
C# · Ruby · PHP · Lua**

Run and debug them with code written the usual way, or in your language by
using the second ending shown (such as `.bpy`).

## <img src="docs/h-how-light-is-it.svg" alt="🪶 How light is it" width="100%">

<p align="center">
  <img src="docs/memory.svg" alt="Memory in one reading: Bhasha 108 MB, VS Code 1,126 MB" width="90%">
</p>

One reading on that laptop (29 November 2026), with the same folder, the same
file and one terminal in each editor:

| | Bhasha | VS Code |
|---|---|---|
| Memory (Task Manager) | 108 MB | 1,126 MB |
| Processes | 3 | 15 |
| Program on disk | about 30 MB | 1,143 MB |
| Extensions and saved data | not measured | 934 MB |

> [!NOTE]
> **Read these numbers with care.**
> - VS Code was also running Dart tools and Copilot. Bhasha's Smart help was off.
>   With Smart help on for a Dart project, Bhasha used about 590 MB in an
>   earlier reading.
> - Language tools such as Flutter or Python are needed by both editors and are
>   not counted.
> - Your computer and your setup will give other numbers.

## <img src="docs/h-install.svg" alt="📦 Install" width="100%">

Download `BhashaSetup.exe` from the
[latest release](https://github.com/Vivek76760/bhasha-code-editor/releases/latest)
and run it. It installs for one person, so no admin password is needed. It
needs 64-bit Windows 10 (version 1809) or newer. It includes the Indian code
words add-on and the Microsoft C++ files the app needs. It does not include
Python, Java or other language tools.

> [!IMPORTANT]
> The setup file is not signed, so Windows may show a "Windows protected your
> PC" warning for a downloaded copy.

## <img src="docs/h-what-it-can-do.svg" alt="✨ What it can do" width="100%">

- Explorer with This PC, drives and folders
- File tabs, a **+** button for a new file, line numbers and code colouring
- Enter starts the new line at the right distance from the left
- Word suggestions, and optional Smart help from the language's own server
- Rename a name everywhere, and format code
- Find and replace, and search across all files
- Red underlines on lines with errors
- Terminals: PowerShell, CMD, WSL and Git Bash (WSL and Git Bash must be installed)
- Run, debug and stop programs in 14 computer languages
- Run and debug Cargo, Go, C# and Flutter projects
- Open files over 1 MB (up to 100 MB)
- Open and save files on a Linux server over SSH
- Output tab that shows Indian letters properly and takes your typed answers
- Git panel: changes, commit, pull, push and history
- Push to GitHub button
- Add-ons that can be installed and deleted, several at once
- Menu items show their keyboard shortcuts

## <img src="docs/h-what-you-need.svg" alt="🧰 What you need" width="100%">

- 64-bit Windows 10 (1809) or newer, or Windows 11
- The tools of the languages you use (see Debugging), added to PATH
- Git (to push to GitHub)
- Windows OpenSSH client (only for server files)
- Microsoft Visual C++ Redistributable (x64), only if you build it yourself
  and the app does not start

## <img src="docs/h-run-and-debug.svg" alt="▶️ Run and debug" width="100%">

Click a line number to add a red dot (breakpoint), then click ▶. ▶ runs the
program, and stops at red dots if there are any. The bug button (F5) starts
debugging; **Run** in the debug panel (Ctrl+F5) ignores the dots.

| Language | Needs on your computer |
|---|---|
| Python | Python |
| JavaScript (`.js`, `.mjs`, `.cjs`) | Node.js |
| TypeScript (`.ts`, `.mts`, `.cts`) | Node.js 24 or newer |
| Go (`.go`) | Go and Delve (`dlv`) |
| Rust (`.rs`) | Rust with the `x86_64-pc-windows-gnu` target, plus GCC and GDB |
| C# (`.cs`) | .NET SDK and netcoredbg |
| Dart (`.dart`) | Dart SDK (comes with Flutter) |
| Flutter apps | Flutter, and a device it can run on |
| Java (`.java`) | Java JDK 17 or newer |
| C and C++ (`.c`, `.cpp`, `.cc`, `.cxx`) | GCC and GDB (with Python), for example WinLibs |
| Kotlin (`.kt`) | Kotlin compiler and Java JDK 17 or newer |
| Ruby (`.rb`) | Ruby |
| PHP (`.php`) | PHP with Xdebug 3 |
| Lua (`.lua`) | Lua 5.4 or newer |

The app downloads nothing. Some tools are looked for on the PATH and also in
`D:\devtools` (`mingw64`, `go`, `gopath`, `dotnet`, `netcoredbg`, `kotlinc`,
`ruby`, `php`, `lua`). For Rust run once:
`rustup target add x86_64-pc-windows-gnu`.

### Projects

The app finds the project from the file on screen, and asks if you trust the
folder before running it.

| Project | Found by |
|---|---|
| Rust (Cargo) | `Cargo.toml`, with the file under `src` |
| Go | `go.mod` |
| C# | a `.csproj` file |
| Flutter | `pubspec.yaml` that uses Flutter, with the file under `lib` |

A red dot in any file of the project makes ▶ stop there. For Flutter you also
get hot reload and hot restart.

Not supported yet: C and C++ programs made of several files, and Java or
Gradle projects. For these and other single files, only the opened file is
built.

### Other notes

- TypeScript types are removed, not checked. `enum`, `namespace` with code,
  constructor parameter properties and `.tsx` files do not work.
- In Lua, code inside coroutines does not pause.
- A program that waits for more typed input keeps running; press
  **End input** in the Output tab.
- A Go `_test.go` file runs its package's tests; it pauses only inside the
  opened test file.
- Sample files for testing are in the `addons` folder.

## <img src="docs/h-smart-help-rename-and-format.svg" alt="⭐ Smart help, rename and format" width="100%">

**Smart help** (the star icon) gives better suggestions using the language's
own server. It is off by default because it needs much more memory. It has
been tried mainly with Dart.

| Language | Install |
|---|---|
| Dart | comes with Flutter |
| Go | `go install golang.org/x/tools/gopls@latest` |
| Rust | `rustup component add rust-analyzer` |
| C and C++ | clangd |
| Python | `pip install python-lsp-server` |

**Rename everywhere** (the pencil icon or F2) needs Smart help to be on. It
shows how many places will change and asks first.

**Format code** (the wand icon or Shift+Alt+F) uses `dart format`, `gofmt`,
`rustfmt`, `clang-format` or `black`, whichever fits the file. It has been
tried with Dart, Go and Rust.

## <img src="docs/h-big-files.svg" alt="📚 Big files" width="100%">

A file over 1 MB opens in a simple view that draws only the lines on screen.
You can find text, go to a line, and change, add or delete one line at a time.
There is no colouring, suggestion or error check. Files over 100 MB do not
open.

## <img src="docs/h-files-on-a-server-ssh.svg" alt="🌐 Files on a server (SSH)" width="100%">

Choose **File → Open from Server (SSH)**, write `name@address`, and give your
key file. The app never asks for or stores a password. For a new server, press
**SSH terminal** once and check the question it asks.

- Linux servers, text files up to 1 MB.
- A key with a passphrase may not work in the file window.
- If the file changed on the server after you opened it, the app does not
  overwrite it.
- Run programs in the SSH terminal.

> [!WARNING]
> This is new: it has been tried against an SSH server in WSL on one laptop.
> Try it on a test file before using it on files you care about.

## <img src="docs/h-add-ons.svg" alt="🧩 Add-ons" width="100%">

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
| `indian_all.json` | Words in 16 Indian languages for all 14 computer languages |
| `run_dart.json` | Run `.dart` files (needs Dart) |
| `run_javascript.json` | Run `.js` files (needs Node.js) |

To keep the editor light, VS Code style extensions are not built in.

An add-on can also say how to run a kind of file:

```
{
  "name": "Run JavaScript",
  "runners": [ { "extension": "js", "run": "node {file}" } ]
}
```

The program must already be on your computer. The app shows the command and
asks before the first run.

## <img src="docs/h-error-underlines.svg" alt="🔴 Error underlines" width="100%">

Bhasha asks "Do you trust this folder?" first; files in other folders are not
checked. A file is checked when you open it and when you save it (Ctrl+S).
Dart, C# and Kotlin are checked only on save, because they take longer. The
check uses the language's own tool, which closes afterwards. The file is not
run. Click an error below the file to go to its line.

For Python, JavaScript, TypeScript, Ruby, PHP and Lua only writing mistakes
(syntax errors) are found, not mistakes such as a wrong name. These are also
checked when you stop typing. For the other languages the compiler's errors
are shown. Warnings are not shown.

## <img src="docs/h-commands-in-hindi.svg" alt="⌨️ Commands in Hindi" width="100%">

After installing Hindi Commands, a box appears under the terminal.
Type in Devanagari or English letters, for example `folder banao test`.
The app shows the real command first. Nothing runs until you press **Run**.
Press **?** to see all commands.

## <img src="docs/h-programs-in-your-language.svg" alt="🗣️ Programs in your language" width="100%">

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

Languages: Hindi, Marathi, Nepali, Sanskrit, Maithili, Konkani, Bengali,
Assamese, Odia, Telugu, Tamil, Kannada, Malayalam, Gujarati, Punjabi and Urdu.

The Hindi, Odia and Telugu examples have been checked by people who know
these languages. The other languages are drafts. Corrections are welcome.

Not yet included: Bodo, Dogri, Kashmiri, Manipuri, Santali and Sindhi.

## <img src="docs/h-other-computer-languages-in-your-language.svg" alt="🌈 Other computer languages in your language" width="100%">

Install `addons/indian_all.json` from the puzzle icon (the setup file already
includes it). Save the file with one of these endings, then click ▶. Each needs
the same tools as the usual file.

| Language | Ending | Language | Ending |
|---|---|---|---|
| Python | `.bpy` | Rust | `.brs` |
| JavaScript | `.bjs` | TypeScript | `.bts` |
| Dart | `.bdart` | Java | `.bjava` |
| Kotlin | `.bkt` | Go | `.bgo` |
| C | `.bc` | C++ | `.bcpp` |
| C# | `.bcs` | Ruby | `.brb` |
| PHP | `.bphp` | Lua | `.blua` |

```
काम main() {
    मानो बदलनीय कुल = 0;
    हर संख्या में 1..4 {
        कुल += संख्या;
    }
    println!("{}", कुल);
}
```

- The words are drafts, not yet checked by native speakers.
- A word of the language cannot be used as your own name.
- Library names (such as `console.log`, `println!`), `main` and most error
  messages stay in English.
- One file only: a file in your language cannot bring in your other files.
- Code written in Indian words cannot be formatted yet.

## <img src="docs/h-push-to-github.svg" alt="🚀 Push to GitHub" width="100%">

The folder must already be a Git project with a GitHub address.
Sign in is done by Git itself. The app does not store your password or token.
Check the list of changed files before you press **Push**.

## <img src="docs/h-known-limits.svg" alt="⚠️ Known limits" width="100%">

- Windows only.
- No extension marketplace and no AI assistant.
- In terminal tabs, Indian words may have wider spaces around them.
- Without Smart help, suggestions are simple: words from the file and the
  language.
- Files over 100 KB are not coloured and get no suggestions.
- Search in all files skips files over 1 MB.
- When a `.bpy` program fails, common errors are also explained in Hindi,
  Odia or Telugu. Other messages, and the line under the file, are in English.
- Right-to-left writing (Urdu) is not tested.

## <img src="docs/h-build-from-source.svg" alt="🔧 Build from source" width="100%">

Needs Flutter (tested with 3.41.7) and Visual Studio Build Tools (C++).

```
flutter pub get
flutter build windows --release
```

The app is created in `build\windows\x64\runner\Release`.
Copy that whole folder, not only the `.exe` file.

To make `BhashaSetup.exe`, build the app first, then compile
`installer\bhasha.iss` with Inno Setup 7. The file appears in
`build\installer`.

## <img src="docs/h-licence.svg" alt="📄 Licence" width="100%">

Copyright 2026 Vivek M.
Released under the Apache License 2.0. See [LICENSE](LICENSE).

The folders `packages/xterm` and `packages/flutter_pty` are changed copies of
other people's packages. They keep their own MIT licences.
