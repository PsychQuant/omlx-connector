## MODIFIED Requirements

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

### Requirement: The output file is new and private

The server SHALL create the output file itself, with read and write access for the user only, from the moment it is created, also when the folder has an access list that new files take over. A disk without access lists, such as exFAT, SHALL be accepted; such a disk does not keep other users out. It SHALL NOT replace or change anything that exists at that path, also not a symbolic link. Before the model is asked, it SHALL refuse a path that exists or that cannot be the name of a file, a folder that does not exist, a folder that the user cannot write in, a hidden file, a hidden folder, and `~/Library` except `CloudStorage` and `Mobile Documents`, by whatever path the folder is named. Programs take their settings, and the system what to start, from such places. When the result cannot be written completely, the file SHALL be removed and the call SHALL fail. When the folder refuses to delete it, the file SHALL be emptied, and the error SHALL say that it is still there.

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

### Requirement: A request that takes too long is reported as that

When oMLX does not answer within the time limit, the error of any tool SHALL name the address, the limit as it was set, and `OMLX_TIMEOUT`, and SHALL NOT say that no server responds.

#### Scenario: A request takes too long

- **WHEN** oMLX accepts a request and does not answer within the limit
- **THEN** the error names the limit

##### Example: the time limit

- **GIVEN** a server that answers after 1.3 seconds, and a limit of 0.5 seconds
- **WHEN** `local_summarize` is called with a text, and with file paths
- **THEN** both errors contain `did not answer within 0.5 seconds`, `OMLX_TIMEOUT` and the address
