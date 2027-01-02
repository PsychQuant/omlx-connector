# file-delegation Specification

## Purpose

Claude is a cloud model. Text in a tool call has already reached it, and so does everything in the reply. This capability lets a caller hand over a file that Claude has not read, and get the result in another file, so that the content reaches only the local model.

### Terms

- **The file tools** are `local_summarize`, `local_rewrite`, `local_classify` and `local_complete`.
- **A file call** is a call of a file tool with `input_path`.
- **The content** is the text of the input file, the result of the model, and what the model says about them, such as its reasoning.

### Limits

- The server cannot know whether Claude has read a file already, or reads it later.
- The server reads any file that the user can read. When Claude Code is set to refuse a file to Claude, a file call is a way around that: it can write a copy.
- A file call sends the whole text in one request. A text that is too long for the model or for the time limit fails or is cut off.

## Requirements

### Requirement: A file tool takes a file instead of the text

Every file tool SHALL accept `input_path` and `output_path`. Both SHALL be absolute paths or start with `~/`. `local_summarize`, `local_rewrite` and `local_classify` SHALL take either `text` or `input_path`, and refuse a call with both or with neither. An empty `text` counts as not given. `local_complete` always takes `prompt`; in a file call the text of the file follows the prompt. `input_path` without `output_path`, and `output_path` without `input_path`, SHALL be refused.

The output file SHALL hold the result of the model, with a line break at the end. For `local_classify` it SHALL hold a JSON object with the category, whether the answer was one of the categories, and the answer itself.

#### Scenario: The result goes to the output file

- **WHEN** a file tool is called with the path of a text file and the path of a file that does not exist
- **THEN** the model gets the text of the input file, and the result is in the output file

##### Example: every file tool

- **GIVEN** an input file with the text `SECRET-INPUT`, and a model that answers `SECRET-RESULT alpha`
- **WHEN** each file tool is called with that file and a new output path
- **THEN** the request to the model contains `SECRET-INPUT`, and the output file contains `SECRET-RESULT`

##### Example: what the files hold

- **GIVEN** a model that answers `SECRET-RESULT alpha`
- **WHEN** `local_rewrite` and `local_classify` with the categories `alpha` and `beta` are called with file paths and an empty `text`
- **THEN** the first file is `SECRET-RESULT alpha` and a line break, and the second is JSON with `category` `alpha`, `matched` true and `raw_response` `SECRET-RESULT alpha`

#### Scenario: The parameters do not fit together

- **WHEN** a call mixes the two forms, or leaves out half of one
- **THEN** the call is refused before the model is asked

##### Example: refused combinations

| text | input_path | output_path | the error names |
|---|---|---|---|
| given | given | given | `not both` |
| - | - | - | `text or input_path is required` |
| - | given | - | `output_path is required` |
| given | - | given | `output_path goes only with input_path` |
| - | a number | given | `input_path must be a non-empty string` |
| - | `notes.txt` | given | `input_path must be an absolute path` |

---
### Requirement: The reply to a file call holds no content

The reply to a file call SHALL hold only: the name of the task, the two paths, the number of characters of the input, whether the result was cut off at the token limit, the model, the time, a fixed note, and for `local_classify` whether the answer was one of the categories. The output file of `local_classify` SHALL be JSON with `task`, `category`, `matched`, `raw_response`, `model` and `elapsed_seconds`; that of every other tool SHALL be the plain result. The reply SHALL NOT hold the size of the output: the caller wrote the question, and could tell `yes` from `no` by the size. When the result was cut off, the note SHALL say that the end is missing. An error of a file call SHALL NOT hold text of the input file or text that oMLX sent. When oMLX answers with an error, the message SHALL name the status, or, for a missing or refused API key and for a refused redirect, say what to do. It SHALL NOT tell the caller to read the log of oMLX.

This protects against seeing the content by accident. It does not stop a caller that goes looking: the file system shows the size of a file, and `cut_off`, the time and `matched` say a little too.

#### Scenario: The call succeeds

- **WHEN** a file call succeeds
- **THEN** the reply holds none of the content

##### Example: nothing of the input, the result or the reasoning

- **GIVEN** an input file with `SECRET-INPUT`, and a model that answers `SECRET-RESULT alpha` with the reasoning `SECRET-THOUGHT`
- **WHEN** each file tool is called with file paths
- **THEN** no reply contains `SECRET`, and the reply of `local_classify` does not name the category `alpha`, and no reply holds the size of the output

##### Example: a result that was cut off

- **GIVEN** a model whose answer ends at the token limit
- **WHEN** `local_rewrite` is called with file paths
- **THEN** the reply says `"cut_off" : true` and `the end is missing`

#### Scenario: The request to oMLX fails

- **WHEN** oMLX answers a file call with an error, or cannot be reached
- **THEN** the error says what failed, without text that oMLX sent

##### Example: an error that quotes the request

- **GIVEN** a server that answers with status 400 and the text `cannot parse: SECRET-INPUT`
- **WHEN** `local_summarize` is called with file paths
- **THEN** the error contains `HTTP 400` and does not contain `SECRET`, and no output file exists

##### Example: the text form still shows it

- **GIVEN** the same server
- **WHEN** `local_summarize` is called with `text`
- **THEN** the error contains `cannot parse`


<!-- @trace
source: idd-50-tool-behaviour
updated: 2027-01-02
code:
  - Sources/OmlxConnectorMCP/TextFile.swift
tests:
  - Tests/OmlxConnectorMCPTests/FileDelegationTests.swift
-->

---
### Requirement: Only readable text files are accepted

The input SHALL be a regular file of at most 10 MB with UTF-8 text in it, and not only whitespace. A byte order mark at the start SHALL be dropped. Any other input SHALL be refused with a message that names the path and the problem.

#### Scenario: The input cannot be used

- **WHEN** the input file does not exist, is not a regular file, is too large, is not UTF-8 text or holds no text
- **THEN** the call is refused before the model is asked

##### Example: refused inputs

| input | the error contains |
|---|---|
| a path where nothing is | `No such file` |
| a folder | `not a regular file` |
| a named pipe | `not a regular file` |
| 10 MB and one byte | `larger than 10 MB` |
| the bytes `FF FE 00 41` | `not a UTF-8 text file` |
| text with a zero byte in it | `not a UTF-8 text file` |
| two spaces and a line break | `no text in the file` |

---
### Requirement: The output file is new and private

The server SHALL create the output file itself, with read and write access for the user only, from the moment it is created, also when the folder has an access list that new files take over. A disk without access lists, such as exFAT, SHALL be accepted; such a disk does not keep other users out. It SHALL NOT replace or change anything that exists at that path, also not a symbolic link. Before the model is asked, it SHALL refuse a path that exists or that cannot be the name of a file, a folder that does not exist, a folder that the user cannot write in, a hidden file, a hidden folder, and `~/Library` except `CloudStorage` and `Mobile Documents`, by whatever path the folder is named. Programs take their settings, and the system what to start, from such places. When the result cannot be written completely, the file SHALL be removed and the call SHALL fail. When the caller cancels the call before the file is complete and closed, there SHALL be no output file. When the folder refuses to delete it, the file SHALL be emptied, and the error SHALL say that it is still there, and that it is empty only when it was emptied. When another file is at that path by then, it SHALL stay, and the error SHALL say so. After the file was closed, also when that reported an error, its descriptor SHALL NOT be used.

#### Scenario: The output path cannot be used

- **WHEN** something exists at the output path, or its folder is missing
- **THEN** the call is refused before the model is asked, and nothing is changed

##### Example: refused outputs

| at the output path | the error contains |
|---|---|
| a file | `already exists` |
| a symbolic link to nothing | `already exists` |
| nothing, and the folder is missing | `the folder does not exist` |
| nothing, and the user cannot write in the folder | `no permission to write` |
| `.profile`, a file in `.hidden`, or in a link to `.hidden` | `hidden files` |
| a file in `~/Library`, also written `~/library` or by its path below `/System/Volumes/Data` | `~/Library are refused` |
| nothing, and the path ends with `/` | `has to name a file` |
| nothing, and the name has 300 characters | `File name too long` |

##### Example: a file that appears while the model works

- **GIVEN** an output path that is free, and a model during whose answer another program creates a file there
- **WHEN** the call wants to write the result
- **THEN** the call fails with `already exists`, and the other file is unchanged

##### Example: a disk that is full

- **GIVEN** a limit after 4,096 bytes for every file
- **WHEN** a result of 100,000 characters is written
- **THEN** the call fails with `was removed`, and there is no output file

##### Example: a folder that refuses to delete

- **GIVEN** the same limit, and a folder with the access rule `everyone deny delete_child`
- **WHEN** a result of 100,000 characters is written
- **THEN** the call fails with `is empty now`, and the output file has no content

##### Example: closing fails

- **GIVEN** a system that closes the file and reports an error
- **WHEN** the result is written
- **THEN** the call fails with `was removed`; when another program has put a file at that path in between, the call fails with `another file is there now` and that file is unchanged

##### Example: a call that is cancelled at the end

- **GIVEN** a call that is cancelled while its file is closed
- **WHEN** the file is written
- **THEN** the call ends as cancelled, and there is no output file

#### Scenario: The output file is created

- **WHEN** a file call succeeds
- **THEN** only the user can read the output file

##### Example: access rights

- **GIVEN** a new output path
- **WHEN** `local_summarize` is called with file paths
- **THEN** the output file has the access rights `600`

##### Example: a folder that shares its files

- **GIVEN** a folder with the access rule `everyone allow read,file_inherit`
- **WHEN** a file call writes its result there
- **THEN** the output file has the access rights `600` and no access rule, before the first byte is written and afterwards

##### Example: a disk without access lists

- **GIVEN** a disk that refuses to create a file with an access list, as exFAT does with `EINVAL`
- **WHEN** the output file is created there
- **THEN** it is created without one, and when it has taken over a list from the folder after all, the call fails and there is no file

#### Scenario: The caller cancels

- **WHEN** a file call is cancelled before its file is complete
- **THEN** there is no output file

##### Example: while the file is written

- **GIVEN** a call that is cancelled when its file is about to be created
- **WHEN** the file is written
- **THEN** the call ends as cancelled, and there is no output file


<!-- @trace
source: idd-50-tool-behaviour
updated: 2027-01-02
code:
  - Sources/OmlxConnectorMCP/TextFile.swift
tests:
  - Tests/OmlxConnectorMCPTests/FileDelegationTests.swift
-->

---
### Requirement: Descriptions say what each form protects

The descriptions of the file tools, the skill, the README and `mcpb/PRIVACY.md` SHALL say that text in a parameter has already reached the model that Claude Code runs on, and that a file call keeps the content from it as long as nothing else reads the files. The README and `mcpb/PRIVACY.md` SHALL list the fields of the reply to a file call. The skill SHALL tell the agent not to read the input or the output file in the confidential case.

#### Scenario: An agent reads the tool list

- **WHEN** a client lists the tools
- **THEN** every file tool names both paths and says what the text form does not protect

##### Example: the tool list

- **GIVEN** the list of tools
- **WHEN** the descriptions of the four file tools are read
- **THEN** each contains `input_path` and `has already been sent`, and none contains `never sent` or `never leaves`
- **AND** none of the four is marked as read-only, and none as destructive

---
### Requirement: A request that takes too long is reported as that

When oMLX does not answer within the time limit, the error of any tool SHALL name the address, the limit as it was set, and `OMLX_TIMEOUT`, and SHALL NOT say that no server responds.

#### Scenario: A request takes too long

- **WHEN** oMLX accepts a request and does not answer within the limit
- **THEN** the error names the limit

##### Example: the time limit

- **GIVEN** a server that answers after 1.3 seconds, and a limit of 0.5 seconds
- **WHEN** `local_summarize` is called with a text, and with file paths
- **THEN** both errors contain `did not answer within 0.5 seconds`, `OMLX_TIMEOUT` and the address

---
### Requirement: The name of the model is a known one

The name of the model in the reply of every tool SHALL be the one that was asked for or one that oMLX lists: an answer is made from the text and can hold any name. The server SHALL keep the list when it has got it, so that it does not ask again for every answer.

#### Scenario: An answer names a model

- **WHEN** oMLX answers with the name of another model than the one that was asked for
- **THEN** the reply holds that name only when oMLX lists it

##### Example: a model name from the answer

- **GIVEN** an oMLX that lists the model `listed`, a request for `asked`, and an answer that names `SECRET sentence`, `listed` or `asked`
- **WHEN** the name of the model is passed on
- **THEN** it is `asked`, `listed` and `asked`

##### Example: the list of models

- **GIVEN** an oMLX that answers as `listed`, and cannot give its list the first time
- **WHEN** one answer arrives, and then four at once
- **THEN** the names are `asked` and four times `listed`, and the list was asked for twice

---
### Requirement: Claude Code asks before Claude reads a file of a file call

On macOS 15 or later, the plugin SHALL remember the input and the output of each file call for the session. Claude Code SHALL ask the user before `Read`, `Edit`, a `Grep` that shows lines, a shell command in which a program that shows text gets one of these files, or one that searches the lines of their folder. The question SHALL name every file that the call can show. Where nobody can answer, the call SHALL be refused. After a call that names a file has read it with the user's consent, the plugin SHALL forget that file. A search SHALL NOT make it forget one. Other files and other sessions SHALL NOT be affected.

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

#### Scenario: A command does not show the file

- **WHEN** a shell command names the file and shows nothing of it, or searches other files only
- **THEN** the user is not asked

##### Example: commands

| command | asks |
|---|---|
| `cat talk.txt` | yes |
| `grep -rn secret .` | yes |
| `ls -l talk.txt \| head -1` | no |
| `grep -r --include='*.swift' s .` | no |

<!-- @trace
source: idd-49-ask-before-reading
updated: 2027-01-02
code:
  - plugin/hooks/hooks.json
  - plugin/hooks/local-files.sh
tests:
  - scripts/tests/local-files.test.sh
-->
