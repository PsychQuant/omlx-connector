## ADDED Requirements

### Requirement: Claude Code asks before Claude reads a file of a file call

On macOS 15 or later, the plugin SHALL remember the input and the output of each file call for the session. Before `Read`, `Edit`, a `Grep` that shows lines, or a shell command that names one of these files and a program that shows text, Claude Code SHALL ask the user, and the question SHALL name the file. Where nobody can answer, the call SHALL be refused. After the user has allowed it, the plugin SHALL forget that file. Other files and other sessions SHALL NOT be affected.

#### Scenario: Claude is about to read a file of a local tool

- **WHEN** Claude calls `Read` for the input or the output of a file call in the same session
- **THEN** Claude Code asks the user

##### Example: the input and the output

- **GIVEN** a call with the input `talk.txt` and the output `sub/new.txt`
- **WHEN** Claude reads `talk.txt`, a link to it, or `sub/new.txt`
- **THEN** each time the user is asked, and for `other.txt` the user is not asked

#### Scenario: The user allows it

- **WHEN** the user has allowed one of the files
- **THEN** the plugin does not ask again for that file

##### Example: one of two files

- **GIVEN** the user has allowed `talk.txt`
- **WHEN** Claude reads `talk.txt` and `sub/new.txt`
- **THEN** the user is asked for `sub/new.txt` only
