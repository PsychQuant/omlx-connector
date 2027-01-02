## MODIFIED Requirements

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
