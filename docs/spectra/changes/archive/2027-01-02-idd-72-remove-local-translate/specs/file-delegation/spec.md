## ADDED Requirements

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

## MODIFIED Requirements

### Requirement: The output file is new and private

The server SHALL create the output file itself, with read and write access for the user only, from the moment it is created, also when the folder has an access list that new files take over. A disk without access lists, such as exFAT, SHALL be accepted; such a disk does not keep other users out. It SHALL NOT replace or change anything that exists at that path, also not a symbolic link. Before the model is asked, it SHALL refuse a path that exists or that cannot be the name of a file, a folder that does not exist, a folder that the user cannot write in, a hidden file, a hidden folder, and `~/Library` except `CloudStorage` and `Mobile Documents`, by whatever path the folder is named. Programs take their settings, and the system what to start, from such places. When the result cannot be written completely, the file SHALL be removed and the call SHALL fail. When the caller cancels the call before the file is complete, there SHALL be no output file. When the folder refuses to delete it, the file SHALL be emptied, and the error SHALL say that it is still there.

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

#### Scenario: The caller cancels

- **WHEN** a file call is cancelled before its file is complete
- **THEN** there is no output file

##### Example: while the file is written

- **GIVEN** a call that is cancelled when its file is about to be created
- **WHEN** the file is written
- **THEN** the call ends as cancelled, and there is no output file
