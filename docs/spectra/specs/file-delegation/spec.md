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

Every file tool SHALL accept `input_path` and `output_path`. Both SHALL be absolute paths or start with `~/`. `local_summarize`, `local_rewrite` and `local_classify` SHALL take either `text` or `input_path`, and refuse a call with both or with neither. `local_complete` always takes `prompt`; in a file call the text of the file follows the prompt. `input_path` without `output_path`, and `output_path` without `input_path`, SHALL be refused.

#### Scenario: The result goes to the output file

- **WHEN** a file tool is called with the path of a text file and the path of a file that does not exist
- **THEN** the model gets the text of the input file, and the result is in the output file

##### Example: every file tool

- **GIVEN** an input file with the text `SECRET-INPUT`, and a model that answers `SECRET-RESULT alpha`
- **WHEN** each file tool is called with that file and a new output path
- **THEN** the request to the model contains `SECRET-INPUT`, and the output file contains `SECRET-RESULT`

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

The reply to a file call SHALL hold only: the name of the task, the two paths, the number of characters of the input and of the output, whether the result was cut off at the token limit, the model, the time, and a fixed note. For `local_classify` it SHALL say whether the answer was one of the categories, and SHALL NOT hold the number of characters of the output: the caller knows the categories and could tell from the number which one it was. An error of a file call SHALL NOT hold text of the input file or text that oMLX sent. When oMLX answers with an error, the message SHALL name the status.

#### Scenario: The call succeeds

- **WHEN** a file call succeeds
- **THEN** the reply holds none of the content

##### Example: nothing of the input, the result or the reasoning

- **GIVEN** an input file with `SECRET-INPUT`, and a model that answers `SECRET-RESULT alpha` with the reasoning `SECRET-THOUGHT`
- **WHEN** each file tool is called with file paths
- **THEN** no reply contains `SECRET`, and the reply of `local_classify` neither names the category `alpha` nor holds the number of characters of the output

##### Example: a result that was cut off

- **GIVEN** a model whose answer ends at the token limit
- **WHEN** `local_rewrite` is called with file paths
- **THEN** the reply says `"cut_off" : true`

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

The server SHALL create the output file itself, with read and write access for the user only, and SHALL NOT replace or change anything that exists at that path, also not a symbolic link. Before the model is asked, it SHALL refuse a path that exists or that cannot be the name of a file, a folder that does not exist, and a folder that the user cannot write in.

#### Scenario: The output path cannot be used

- **WHEN** something exists at the output path, or its folder is missing
- **THEN** the call is refused before the model is asked, and nothing is changed

##### Example: refused outputs

| at the output path | the error contains |
|---|---|
| a file | `already exists` |
| a symbolic link to nothing | `already exists` |
| nothing, and the folder is missing | `the folder does not exist` |
| nothing, and the path ends with `/` | `has to name a file` |
| nothing, and the name has 300 characters | `File name too long` |

##### Example: a file that appears while the model works

- **GIVEN** an output path that is free, and a model during whose answer another program creates a file there
- **WHEN** the call wants to write the result
- **THEN** the call fails with `already exists`, and the other file is unchanged

#### Scenario: The output file is created

- **WHEN** a file call succeeds
- **THEN** only the user can read the output file

##### Example: access rights

- **GIVEN** a new output path
- **WHEN** `local_summarize` is called with file paths
- **THEN** the output file has the access rights `600`

---
### Requirement: Descriptions say what each form protects

The descriptions of the file tools, the skill, the README and `mcpb/PRIVACY.md` SHALL say that text in a parameter has already reached the model that Claude Code runs on, and that a file call keeps the content from it as long as nothing else reads the files. The skill SHALL tell the agent not to read the input or the output file in the confidential case.

#### Scenario: An agent reads the tool list

- **WHEN** a client lists the tools
- **THEN** every file tool names both paths and says what the text form does not protect

##### Example: the tool list

- **GIVEN** the list of tools
- **WHEN** the descriptions of the four file tools are read
- **THEN** each contains `input_path` and `has already been sent`, and none contains `never sent` or `never leaves`
- **AND** none of the four is marked as read-only, and none as destructive
