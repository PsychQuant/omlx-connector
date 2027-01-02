## MODIFIED Requirements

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
