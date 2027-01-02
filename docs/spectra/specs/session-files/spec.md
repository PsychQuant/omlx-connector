# session-files Specification

## Purpose

What `omlx-claude` gives to oMLX and Claude Code, and how.

## Requirements

### Requirement: The launcher puts no key on a command line

`omlx-claude` SHALL pass its settings to Claude Code as the path of a file that only the user can read. It SHALL NOT add a key to a command line.

#### Scenario: The key is not on a command line

- **WHEN** the key is in `OMLX_TOKEN`
- **THEN** the key is in files that only the user can read, and in no argument

##### Example: who can read the files

- **GIVEN** a session with a key
- **WHEN** the files of the session are listed
- **THEN** every file with the key has the mode 0600, and every folder 0700


<!-- @trace
source: idd-8-session-files
updated: 2027-01-02
code:
  - Sources/OmlxClaude/SessionFolder.swift
  - Sources/OmlxClaude/main.swift
  - Sources/OmlxClaude/LaunchSettings.swift
  - Sources/OmlxClaude/ManagedSources.swift
tests:
  - Tests/OmlxConnectorMCPTests/SessionFolderTests.swift
  - Tests/OmlxConnectorMCPTests/LauncherTests.swift
  - scripts/tests/launcher.test.sh
  - scripts/tests/headed/claude-code.test.sh
-->

---
### Requirement: The files of a launch stay as long as something uses them

The folder with these files SHALL be readable for the user only. It SHALL be removed after the session ends, at once or at a later launch. It SHALL NOT be removed while the process of the launch runs, while another process of the user names it, or while a background session of Claude Code does. When it cannot be made, `omlx-claude` SHALL refuse to launch.

#### Scenario: The Mac stops in the middle of a session

- **WHEN** the process of a session is gone and its folder is not
- **THEN** the next launch removes the folder

##### Example: the next launch

- **GIVEN** the folder of an ended session, whose process number belongs to another process now, and the folder of a running session
- **WHEN** `omlx-claude` starts
- **THEN** the first folder is gone and the second is not

#### Scenario: A background session goes on

- **WHEN** the process of the launch has ended and a background session still uses its settings
- **THEN** the files stay until that session is deleted

##### Example: its record names the file

- **GIVEN** `jobs/1a/state.json` in the folder of Claude Code, which names the settings of an ended launch
- **WHEN** `omlx-claude` starts
- **THEN** the folder of that launch is still there


<!-- @trace
source: idd-8-session-files
updated: 2027-01-02
code:
  - Sources/OmlxClaude/SessionFolder.swift
  - Sources/OmlxClaude/main.swift
  - Sources/OmlxClaude/LaunchSettings.swift
  - Sources/OmlxClaude/ManagedSources.swift
tests:
  - Tests/OmlxConnectorMCPTests/SessionFolderTests.swift
  - Tests/OmlxConnectorMCPTests/LauncherTests.swift
  - scripts/tests/launcher.test.sh
  - scripts/tests/headed/claude-code.test.sh
-->

---
### Requirement: oMLX gets the key of the launch

When the key comes from `OMLX_TOKEN` and the settings of oMLX on this Mac have another one or none, `omlx-claude` SHALL give `omlx launch` a copy of those settings with the key of this launch. Claude Code SHALL get the variables of the user back, and so SHALL everything that it starts. When the settings of oMLX cannot be read, nothing SHALL change for it.

#### Scenario: oMLX asks for its models

- **WHEN** the key is in `OMLX_TOKEN` only
- **THEN** oMLX asks its server with that key

##### Example: which settings oMLX gets

- **GIVEN** settings of oMLX with the port 9000 and the key `old`
- **WHEN** the launch has the key `new`
- **THEN** oMLX gets settings with the port 9000 and the key `new`


<!-- @trace
source: idd-8-session-files
updated: 2027-01-02
code:
  - Sources/OmlxClaude/SessionFolder.swift
  - Sources/OmlxClaude/main.swift
  - Sources/OmlxClaude/LaunchSettings.swift
  - Sources/OmlxClaude/ManagedSources.swift
tests:
  - Tests/OmlxConnectorMCPTests/SessionFolderTests.swift
  - Tests/OmlxConnectorMCPTests/LauncherTests.swift
  - scripts/tests/launcher.test.sh
  - scripts/tests/headed/claude-code.test.sh
-->

---
### Requirement: Each argument is read by the program that it is for

`omlx-claude` SHALL answer `-v`, `--version`, `-h` and `--help` itself only before the first `--`, and not when one is the value of an option of oMLX. It SHALL refuse a `--settings` after a second `--` that follows an option, because Claude Code can read that `--` as the value of the option.

#### Scenario: An argument belongs to Claude Code

- **WHEN** an option stands after the first `--`
- **THEN** Claude Code gets it

##### Example: options after the separator

- **GIVEN** the arguments `-- -v`
- **WHEN** `omlx-claude` reads them
- **THEN** it does not print its own version

#### Scenario: A separator can be a value

- **WHEN** a `--settings` follows a `--` that follows an option of Claude Code
- **THEN** the launch is refused, and the message names that option

##### Example: a settings option behind it

- **GIVEN** the arguments `-- --append-system-prompt -- --settings {}`
- **WHEN** `omlx-claude` reads them
- **THEN** it refuses, and the message contains `--append-system-prompt`


<!-- @trace
source: idd-8-session-files
updated: 2027-01-02
code:
  - Sources/OmlxClaude/SessionFolder.swift
  - Sources/OmlxClaude/main.swift
  - Sources/OmlxClaude/LaunchSettings.swift
  - Sources/OmlxClaude/ManagedSources.swift
tests:
  - Tests/OmlxConnectorMCPTests/SessionFolderTests.swift
  - Tests/OmlxConnectorMCPTests/LauncherTests.swift
  - scripts/tests/launcher.test.sh
  - scripts/tests/headed/claude-code.test.sh
-->

---
### Requirement: The proxy exemption in force is the one that is checked

The check of the proxy exemption SHALL use the managed value, else the one in a `--settings` of the user, else the one of this launch.

#### Scenario: Managed settings name another address of this Mac

- **WHEN** the exemption that will be in force names that address
- **THEN** the launch is not refused

##### Example: an exemption in the settings of the user

- **GIVEN** the managed address `127.0.0.2` and a `--settings` whose `no_proxy` is `127.0.0.2`
- **WHEN** `omlx-claude` checks them
- **THEN** it launches

<!-- @trace
source: idd-8-session-files
updated: 2027-01-02
code:
  - Sources/OmlxClaude/SessionFolder.swift
  - Sources/OmlxClaude/main.swift
  - Sources/OmlxClaude/LaunchSettings.swift
  - Sources/OmlxClaude/ManagedSources.swift
tests:
  - Tests/OmlxConnectorMCPTests/SessionFolderTests.swift
  - Tests/OmlxConnectorMCPTests/LauncherTests.swift
  - scripts/tests/launcher.test.sh
  - scripts/tests/headed/claude-code.test.sh
-->