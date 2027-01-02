## MODIFIED Requirements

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

## ADDED Requirements

### Requirement: The plugin does not download for a macOS that is too old

Before it downloads a program, the plugin SHALL compare the macOS of this Mac with the oldest one that the package supports. When it is older, the plugin SHALL download nothing, SHALL name both versions, and SHALL keep a program that is installed.

#### Scenario: The Mac has an older macOS

- **WHEN** the plugin wants a newer program on a macOS that is too old
- **THEN** it downloads nothing and says which macOS the program needs

##### Example: macOS 14

- **GIVEN** macOS 14.7 and no installed program
- **WHEN** the plugin wants version 9.9.9
- **THEN** it installs nothing, and the message contains `needs macOS 15, and this Mac has 14.7`
