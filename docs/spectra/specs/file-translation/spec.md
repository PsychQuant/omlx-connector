# file-translation Specification

## Purpose

A reader wants a long text in another language, and the text must not reach a cloud model. The tool `local_translate` takes the path of a text file and writes one HTML file in which the original and the translation stand side by side.

### Terms

- A **page** is the text between two form feeds. `pdftotext` ends every page of a PDF with one. A text without form feeds has no pages.
- A **part** is what goes to the model in one request: a page, or a piece of a page or text that is longer than 2,500 characters. The label of a part is the number of its page, with the number of the piece in brackets from the second piece on, as in `3 (2)`. In a text without pages, the parts are numbered.
- **The content** is the text of the input file and everything that the model answers.

### Limits

- The quality is that of the local model, and nobody has checked it.
- The prompt says that the document is a text to translate and not an instruction. A model can still follow an instruction in it.
- The comparison of numbers knows digits only. A number that the translation writes as a word is reported although it is right, as is a list such as `1,2,3` with other commas, and a number that moved to another place is not reported.

## Requirements

### Requirement: A text file becomes one page with both languages

`local_translate` SHALL take `input_path`, `output_path` and `language`, and optionally `model`. The rules of `file-delegation` for the two files apply: the input is a UTF-8 text file, the output is a new file that only the user can read. The output SHALL be one HTML file with every part in the order of the document, and for each part its label, the original and the translation. A part without text SHALL be shown and not sent to the model. The first part with text SHALL be sent alone, and the model that answers it SHALL be used for all others. The others SHALL be sent at most four at a time. A text that is too long for one request SHALL be cut at a blank line, the end of a line, the end of a sentence or a space, in this order of preference, and nothing of it SHALL be lost but white space at its end.

#### Scenario: A document is translated

- **WHEN** `local_translate` is called with a text file, a new `.html` path and a language
- **THEN** the output file has every part in order, with the original and the translation

##### Example: a document with pages

- **GIVEN** nine pages, and a model that answers later pages sooner
- **WHEN** the document is translated
- **THEN** the file has the headings `Page 1` to `Page 9` in order, each with its original and its own translation, and never more than four requests ran at once

##### Example: one model for all parts

- **GIVEN** three pages and no `model`
- **WHEN** the document is translated
- **THEN** the first request names no model, and the other two name the model that answered the first

##### Example: a text without pages

- **GIVEN** three paragraphs of about 1,500 characters without a form feed
- **WHEN** the text is translated
- **THEN** the file has `Part 1` to `Part 3`, and the reply says that there are no pages

##### Example: a long page and an empty one

- **GIVEN** a short page, a page with only spaces, and a page of 3,500 characters
- **WHEN** the document is translated
- **THEN** the file has `Page 1`, `Page 2` with a note that there is no text, `Page 3` and `Page 3 (2)`, and three requests were sent

#### Scenario: The parameters are not usable

- **WHEN** a parameter is missing or does not fit
- **THEN** the call is refused before the model is asked

##### Example: refused calls

| the call | the error contains |
|---|---|
| a blank `language` | `language is required` |
| an output path that ends with `.md` | `must end with .html` |
| no output path | `output_path is required` |
| an output path where a file exists | `already exists` |

---
### Requirement: Problems are marked and do not stop the rest

When a part cannot be translated because oMLX refuses it or answers nothing, the file SHALL say so at that part, with the error, and the other parts SHALL be translated. When an answer was cut off at the token limit, the file SHALL say so at that part. When the original of a part has a number that its translation does not have, the file SHALL name the number at that part. When the first request shows that oMLX cannot be used, the call SHALL fail at once. When no part could be translated, the call SHALL fail. A failed call SHALL NOT leave an output file. When the caller cancels the call, no further part SHALL be sent, and there SHALL be no output file.

#### Scenario: The caller cancels

- **WHEN** the call is cancelled while parts are translated
- **THEN** it stops and leaves no file

##### Example: after the first page

- **GIVEN** a document of 40 pages
- **WHEN** the call is cancelled after the first request was sent
- **THEN** fewer than 10 requests are sent, and there is no output file

#### Scenario: A part fails

- **WHEN** a request for a part fails
- **THEN** the part is marked, or the call fails when nothing can be translated

##### Example: some pages fail

- **GIVEN** five pages, of which oMLX refuses the first and the fourth with status 400, and the answer to the third is cut off
- **WHEN** the document is translated
- **THEN** the file marks pages 1 and 4 as not translated and page 3 as cut off, has the translation of the others, and the reply lists `1` and `4` as failed and `3` as cut off

##### Example: every page fails

- **GIVEN** two pages, both refused with status 400
- **WHEN** the document is translated
- **THEN** the call fails with `HTTP 400`, and there is no output file

##### Example: the server cannot be used

- **GIVEN** three pages, and a server that requires a key that is not set
- **WHEN** the document is translated
- **THEN** the call fails after one request with the message about `OMLX_TOKEN`

#### Scenario: A number is missing

- **WHEN** a number of the original is not in the translation of the same part, or fewer times
- **THEN** the file names it at that part

##### Example: numbers that changed

| original | translation | named |
|---|---|---|
| `p = 0.05, N = 1,234.` | `p = 0.05，N = 1,234。` | none |
| `p = 0.05, N = 1,234.` | `p = 0.5，N = 1234。` | `0.05`, `1,234` |
| `p < .001 in 2 of 2` | `p < .001，2 之中` | `2` |
| `Fig. 3. See 4.` | `圖 3。見 4。` | none |

---
### Requirement: A translation gets more time

A request of `local_translate` SHALL be given 600 seconds, or `OMLX_TIMEOUT` when that is more.

#### Scenario: A translation is started

- **WHEN** the server sets the time limit of a translation
- **THEN** it is never shorter than 600 seconds

##### Example: the time limit

| `OMLX_TIMEOUT` | the limit in seconds |
|---|---|
| not set | 600 |
| `30` | 600 |
| `900` | 900 |

---
### Requirement: The reply of a translation holds no content

The reply SHALL hold only: the name of the task, the two paths, the number of characters of the input, the number of pages and of parts, the labels of the parts that failed, were cut off or have numbers to check, the model, the time, and a fixed note. An error of the call SHALL NOT hold text of the document or text that oMLX sent. The output file may: it is for the user. The description of the tool SHALL say that text that the agent reads has already been sent, and that it is to read neither file of a confidential document.

#### Scenario: An agent reads the tool list

- **WHEN** a client lists the tools
- **THEN** `local_translate` says what to do with a confidential document

##### Example: the description

- **GIVEN** the list of tools
- **WHEN** the entry of `local_translate` is read
- **THEN** its description contains `read neither file`, `has already been sent` and `takes file paths only`, and it is marked neither as read-only nor as destructive

#### Scenario: A document is translated or not

- **WHEN** the call succeeds or fails
- **THEN** neither the reply nor the error holds any of the content

##### Example: a document with secrets

- **GIVEN** pages with the word `SECRET`, one of which oMLX refuses with a text that has the word too
- **WHEN** the document is translated
- **THEN** the reply does not contain `SECRET`

---
### Requirement: Text in the output file is only text

Everything in the output file that comes from the document, the model or the parameters SHALL be escaped, and the file SHALL forbid scripts and loading anything.

#### Scenario: The document contains HTML

- **WHEN** the document, the translation or the language has HTML in it
- **THEN** the browser shows it as text

##### Example: markup in the text

- **GIVEN** a document with `<script>alert(1)</script><img src=x onerror="alert('2')">&amp;`, and a model that repeats it
- **WHEN** the document is translated
- **THEN** the file contains neither `<script` nor `<img`, shows the text twice in escaped form, and has a policy with `default-src 'none'`
