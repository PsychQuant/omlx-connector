# release-binary Specification

## Purpose

The release binary has to start on macOS 15 and later, although the Mac that builds it is newer and has libraries that older systems lack. This capability describes how the binary is linked, what is checked before it is sent to Apple, and what stops packaging.

### Terms

- A **required** library is one that the binary loads with `LC_LOAD_DYLIB`. When it is missing, macOS stops the program before any of its code runs.
- An **optional** library is one that the binary loads with `LC_LOAD_WEAK_DYLIB`. When it is missing, macOS does not stop the program for that reason alone. The program can still fail when it uses something from the library.
- A **search path** is an `LC_RPATH` entry of the binary.
- **The build** is `scripts/build-binary.sh`. It writes `dist/OmlxConnectorMCP`. Both `scripts/build-release.sh` and the `older macOS` workflow use it.
- **The check** is `scripts/check-release-binary.sh`. It takes the path of a binary. It exits with status 0 when it finds no problem. When it finds problems, it prints every one of them and exits with status 1. When a tool that it needs fails, it stops with a status other than 0.

### Limits

- The check does not find a function that a newer macOS added to a library that macOS 15 also has.
- Starting the binary does not show whether code that runs later needs the missing library.
- The binary is started in GitHub Actions on a recent version of macOS 15, not on 15.0.

## Requirements

### Requirement: The build links libswiftCompatibilitySpan as optional

The build SHALL look for `libswiftCompatibilitySpan.dylib` in the `lib/swift-*/macosx` folders of the toolchain that `xcrun -f swiftc` finds. For each file that it finds, it SHALL tell the linker to link that library as optional, with `-weak_library` and the full path. When that toolchain has no such file, the build SHALL add no linker option for it. The build SHALL compile with the `swift` of that same toolchain, also when another one comes first in `PATH`. It SHALL take the binaries from the folder that this call of `swift build` writes to.

#### Scenario: The toolchain has the library

- **WHEN** the toolchain that `xcrun -f swiftc` finds contains `libswiftCompatibilitySpan.dylib`
- **THEN** the library is optional in `dist/OmlxConnectorMCP`

##### Example: the server starts on macOS 15

- **GIVEN** a binary that the build made on a GitHub runner with Xcode 27, and a Mac with macOS 15 on which `/usr/lib/swift/libswiftCompatibilitySpan.dylib` cannot be loaded
- **WHEN** the binary is started there with `--version`, and then as a server that is asked for its tools
- **THEN** both runs exit with status 0, and the answer contains the tool `local_models`

#### Scenario: The toolchain does not have the library

- **WHEN** the toolchain that `xcrun -f swiftc` finds does not contain `libswiftCompatibilitySpan.dylib`
- **THEN** the build continues without a linker option for the library

#### Scenario: Another swift comes first in PATH

- **WHEN** the `swift` in `PATH` belongs to another toolchain than the one that `xcrun` finds
- **THEN** the build compiles with the one that `xcrun` finds

##### Example: two toolchains

- **GIVEN** a toolchain with the library that `xcrun` finds, and another `swift` first in `PATH`
- **WHEN** the build runs
- **THEN** the first one compiles, and its library is linked as optional

#### Scenario: The result is somewhere else

- **WHEN** an argument of the build changes the folder of the result
- **THEN** the binaries come from that folder

##### Example: a folder of its own for the build

- **GIVEN** an older result in the usual folder
- **WHEN** the build runs with `--scratch-path` and another folder
- **THEN** `dist/OmlxConnectorMCP` is the one from the other folder


<!-- @trace
source: idd-44-one-toolchain
updated: 2027-01-02
code:
  - scripts/build-binary.sh
tests:
  - scripts/tests/build-binary.test.sh
-->

---
### Requirement: The build removes the search paths of the build machine

The build SHALL delete every search path from `dist/OmlxConnectorMCP` except `/usr/lib/swift` and `@loader_path`. After that it SHALL sign the binary ad hoc, so that the changed binary has a valid signature. Apple silicon does not start a binary without one.

#### Scenario: The linker added a search path into Xcode

- **WHEN** the linked binary has a search path into the Xcode of the Mac that builds it
- **THEN** `dist/OmlxConnectorMCP` does not have that search path

##### Example: the check accepts what the build made

- **GIVEN** a binary that the build made on a GitHub runner with Xcode 27
- **WHEN** the check runs on `dist/OmlxConnectorMCP`
- **THEN** the check exits with status 0


<!-- @trace
source: idd-41-release-binary-older-macos
updated: 2026-12-26
code:
  - .github/workflows/older-macos.yml
tests:
  - scripts/tests/check-release-binary.test.sh
-->

---
### Requirement: The check accepts only listed required libraries

The check SHALL compare every required library of the binary with the list `REQUIRED_LIBRARIES` in `scripts/check-release-binary.sh`, and SHALL fail for each one that is not on it. The list holds the libraries that version 0.2.1 required and those that swift-sdk 1.0.0 added. Whoever adds a library to the list has to make sure that macOS 15 has it. The check cannot see this. `libswiftCompatibilitySpan.dylib` is not on the list. The check SHALL also fail when it finds no required library, because a macOS program has at least one.

#### Scenario: Every required library is listed

- **WHEN** the binary requires only libraries that are on the list
- **THEN** the check does not fail for a required library

##### Example: a program that needs only the system library

- **GIVEN** a C program that requires only `/usr/lib/libSystem.B.dylib`
- **WHEN** the check runs on it
- **THEN** the check exits with status 0

#### Scenario: A required library is not listed

- **WHEN** the binary requires a library that is not on the list
- **THEN** the check names the library and exits with status 1

##### Example: the Swift library is required

- **GIVEN** a C program that requires `/usr/lib/swift/libswiftCompatibilitySpan.dylib`
- **WHEN** the check runs on it
- **THEN** the output contains `requires /usr/lib/swift/libswiftCompatibilitySpan.dylib`, and the check exits with status 1

##### Example: another library is required

- **GIVEN** a C program that requires `/usr/lib/libsqlite3.dylib`
- **WHEN** the check runs on it
- **THEN** the output contains `requires /usr/lib/libsqlite3.dylib`, and the check exits with status 1

#### Scenario: The file has no required library

- **WHEN** the check finds no required library in the file
- **THEN** the check asks whether the file is a macOS binary and exits with status 1

##### Example: a text file

- **GIVEN** a text file named `text`
- **WHEN** the check runs on `./text`
- **THEN** the output contains `is ./text a macOS binary`, and the check exits with status 1


<!-- @trace
source: idd-46-swift-sdk-1
updated: 2027-01-02
code:
  - .github/workflows/older-macos.yml
tests:
  - scripts/tests/check-release-binary.test.sh
-->

---
### Requirement: The check refuses other search paths

The check SHALL fail for every search path of the binary except `/usr/lib/swift` and `@loader_path`.

#### Scenario: The binary has a search path of the build machine

- **WHEN** the binary has a search path that is not one of the two
- **THEN** the check names the search path and exits with status 1

##### Example: a search path into an application

- **GIVEN** a C program with the search path `/Applications/Some App.app/lib`
- **WHEN** the check runs on it
- **THEN** the output contains `searches for libraries in /Applications/Some App.app/lib`, and the check exits with status 1


<!-- @trace
source: idd-41-release-binary-older-macos
updated: 2026-12-26
code:
  - .github/workflows/older-macos.yml
tests:
  - scripts/tests/check-release-binary.test.sh
-->

---
### Requirement: The check starts the binary without the Swift compatibility libraries

The check SHALL make a copy of the binary in which every required or optional library named `libswiftCompatibility*` points to a file that does not exist. It SHALL sign the copy ad hoc and start it with `--version`. It SHALL fail when the copy does not exit with status 0. The Mac that runs the check can have the library, so starting the binary itself would prove nothing. The check SHALL leave the binary itself unchanged.

#### Scenario: The library is optional and not needed to start

- **WHEN** the binary links the library as optional and starts without it
- **THEN** the check does not fail for the start

##### Example: an optional library and both permitted search paths

- **GIVEN** a C program that links `/usr/lib/swift/libswiftCompatibilitySpan.dylib` as optional, does not use it, and has the search paths `/usr/lib/swift` and `@loader_path`
- **WHEN** the check runs on it
- **THEN** the check exits with status 0

#### Scenario: The library is optional but needed to start

- **WHEN** the binary links the library as optional and cannot start without it
- **THEN** the check says that the binary does not start and exits with status 1

##### Example: a program that uses the symbol at every start

- **GIVEN** a C program that links `/usr/lib/swift/libswiftCompatibilitySpan.dylib` as optional and exits with status 1 when a symbol of it is missing
- **WHEN** the check runs on it
- **THEN** the output contains `does not start`, and the check exits with status 1


<!-- @trace
source: idd-41-release-binary-older-macos
updated: 2026-12-26
code:
  - .github/workflows/older-macos.yml
tests:
  - scripts/tests/check-release-binary.test.sh
-->

---
### Requirement: Packaging stops when the check fails

`scripts/build-release.sh` SHALL run the check on `dist/OmlxConnectorMCP` after it signs the binary with the Developer ID and before it submits the binary to Apple. When the check fails, the script SHALL stop with a status other than 0. It then submits nothing to Apple and writes no checksum and no Claude Desktop bundle. This also applies when `SKIP_NOTARIZE=1` is set.

No executable check: the script signs with a Developer ID certificate, which the runners of this repository do not have, and the repository has no test that runs it with stand-in tools.

#### Scenario: The check fails during packaging

- **WHEN** the check fails for the signed binary
- **THEN** `scripts/build-release.sh` stops with a status other than 0 before it submits the binary to Apple

<!-- @trace
source: idd-41-release-binary-older-macos
updated: 2026-12-26
code:
  - .github/workflows/older-macos.yml
tests:
  - scripts/tests/check-release-binary.test.sh
-->

---
### Requirement: The plugin does not download for a macOS that is too old

Before it downloads a program, the plugin SHALL compare the macOS of this Mac with the oldest one that the package supports. When it is older, the plugin SHALL download nothing, SHALL name both versions, and SHALL keep a program that is installed.

#### Scenario: The Mac has an older macOS

- **WHEN** the plugin wants a newer program on a macOS that is too old
- **THEN** it downloads nothing and says which macOS the program needs

##### Example: macOS 14

- **GIVEN** macOS 14.7 and no installed program
- **WHEN** the plugin wants version 9.9.9
- **THEN** it installs nothing, and the message contains `needs macOS 15, and this Mac has 14.7`

<!-- @trace
source: idd-46-swift-sdk-1
updated: 2027-01-02
code:
  - plugin/bin/fetch-release-binary.sh
tests:
  - scripts/tests/session-start.test.sh
-->
