## MODIFIED Requirements

### Requirement: Problems are marked and do not stop the rest

When a part cannot be translated because oMLX refuses it, or answers nothing or only white space, the file SHALL say so at that part, with the error, and the other parts SHALL be translated. When an answer that has text was cut off at the token limit, the file SHALL say so at that part. When the original of a part has a number that its translation does not have, the file SHALL name the number at that part. When the first request shows that oMLX or the model cannot be used, which is every error but the statuses 400, 413, 422 and 500 and an empty answer, the call SHALL fail at once. When the first three requests fail, whatever the reason, the call SHALL fail. When four requests in a row fail later because oMLX or the model cannot be used, no more SHALL be sent until oMLX answers a request that is still running, with a translation, with nothing or with a refusal because of the text, and the file SHALL mark what was never sent. A number is made of the digits 0 to 9, also in their wide form. In a number, a minus sign SHALL count, written as `-`, `−`, `–`, `－` or `‐`, and a point or any of these signs after a letter, a digit or a closing bracket SHALL NOT. After a Chinese, Japanese or Korean character, `%`, `‰` or a sign for degrees, a hyphen can be either, and `−` is a minus sign there: a number with such a hyphen SHALL match with and without the sign. When no part could be translated, the call SHALL fail. A failed call SHALL NOT leave an output file; `file-delegation` says what happens when a folder refuses to delete one. When the caller cancels the call before the file is complete, as with every tool that writes a file, no further part SHALL be sent, and there SHALL be no output file.

#### Scenario: The caller cancels

- **WHEN** the call is cancelled while parts are translated
- **THEN** it stops and leaves no file

##### Example: after the first page

- **GIVEN** a document of 40 pages
- **WHEN** the call is cancelled after the first request was sent
- **THEN** fewer than 10 requests are sent, and there is no output file

##### Example: while the file is written

- **GIVEN** a call that is cancelled when its file is about to be created
- **WHEN** the file is written
- **THEN** the call ends as cancelled, and there is no output file

#### Scenario: A part fails

- **WHEN** a request for a part fails
- **THEN** the part is marked, or the call fails when nothing can be translated

##### Example: a model that cannot be used

- **GIVEN** three pages, and a server that answers with 404, 409, 503 or 507
- **WHEN** the document is translated
- **THEN** the call fails with the status after one request

##### Example: a model that refuses every text

- **GIVEN** 30 pages, and a server that answers every request with status 400
- **WHEN** the document is translated
- **THEN** the call fails with `HTTP 400` after three requests

##### Example: a bad start

- **GIVEN** nine pages, and a server that refuses the first with status 400 and does not answer the second in time
- **WHEN** the document is translated
- **THEN** the others are translated, and the reply lists `1` and `2` as failed

##### Example: the server disappears

- **GIVEN** 40 pages, and a server that answers the first two, the second of them late, and cannot be reached for the others
- **WHEN** the document is translated
- **THEN** fewer than 16 requests are sent, the file has two translations, and the reply lists the other 38 pages as failed

##### Example: a short outage

- **GIVEN** 40 pages, and a server that cannot be reached for pages 3 to 8 while it translates page 2
- **WHEN** the document is translated
- **THEN** the reply lists pages 3 to 8 as failed, the others are translated, and up to four are sent at a time again

##### Example: a refusal after an outage

- **GIVEN** 20 pages, and a server that cannot be reached for pages 3 to 8 and then refuses page 2 with status 400
- **WHEN** the document is translated
- **THEN** the reply lists pages 2 to 8 as failed, and the others are translated

##### Example: an answer without text

- **GIVEN** two pages, and a model that answers the second with a space and a line break
- **WHEN** the document is translated
- **THEN** the reply lists page `2` as failed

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
| `r = -0.45` | `r = 0.45` | `-0.45` |
| `-0.45` | `－0.45` | none |
| `r = -0.45, 10^-5` | `r = −0.45，10^–5` | none |
| `Fig.3 and p.12, shown.5 (al.2019)` | `圖3、第12頁、5（2019）` | none |
| `The r was -0.45, p = .05` | `相關為-0.45，p值為.05` | none |
| `介白素-6 於 2019年-2020年` | `interleukin-6 in 2019-2020` | none |
| `interleukin-6, 2019 to 2020` | `介白素-6，2019年-2020年` | none |
| `［2019］-7 〈2019〉-7` | `2019 to 7, 2019 to 7` | none |
| `N = １２` | `N = 12` | none |
| `１` and `１` with an enclosing circle | the same with narrow digits | none |
| `N = １２` | `N = 13` | `12` |
| `為−0.45` | `0.45` | `-0.45` |
| `-0.45` | `為−0.45` | none |
| `5%-10%, 20°-30°` | `5% 至 10%，20 到 30 度` | none |
| `model 2: -0.45` | `模型二-0.45` | `2` |
| `model 2: -0.45` | `模型二 0.45` | `2`, `-0.45` |
| `-3 and 3` | `為-3 與 3` | none |
| `為-3 與 -3` | `-3` | `-3` |
| `95% CI [-0.45, 0.12] (-0.3)` | `95% CI [0.45, 0.12] (0.3)` | `-0.45`, `-0.3` |
| `ＣＯＶＩＤ-19, số-5, （2019）-7` | `19, 5, 2019, 7` | none |
| `10-12 and COVID-19` | `10–12 與 COVID-19` | none |
| `p < .05` | `p < 0.05` | `.05` |

### Requirement: The reply of a translation holds no content

The reply SHALL hold only: the name of the task, the two paths, the number of characters of the input, the number of pages and of parts, the labels of the parts that failed, were cut off or have numbers to check, the model, the time, and a fixed note. The name of the model in the reply of every tool SHALL be the one that was asked for or one that oMLX lists, for which the server asks at most once: an answer is made from the text and can hold any name. An error of the call SHALL NOT hold text of the document or text that oMLX sent. The output file may: it is for the user. A caller that goes looking can still learn a little from the lists of parts, because it chooses `language`. The description of the tool SHALL say that text that the agent reads has already been sent, and that it is to read neither file of a confidential document.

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

##### Example: a model name from the answer

- **GIVEN** an oMLX that lists the model `listed`, a request for `asked`, and an answer that names `SECRET sentence`, `listed` or `asked`
- **WHEN** the name of the model is passed on
- **THEN** it is `asked`, `listed` and `asked`

### Requirement: Text in the output file is only text

Everything in the output file that comes from the document, the model or the parameters SHALL be escaped, the text of an error, the file name and the name of the model too, and the file SHALL forbid scripts and loading anything. It SHALL ask browsers not to translate it: a browser that does sends the text to a server. When this program names the address of oMLX, it SHALL show the scheme, the host and the port and nothing else. Text that oMLX sends is not changed in this respect. This holds in the file, in the reply of every tool, in `--ping` and in the line that the server writes when it starts.

#### Scenario: The document contains HTML

- **WHEN** the document, the translation or the language has HTML in it
- **THEN** the browser shows it as text

##### Example: markup in the text

- **GIVEN** a document with `<script>alert(1)</script><img src=x onerror="alert('2')">&amp;`, and a model that repeats it
- **WHEN** the document is translated
- **THEN** the file contains neither `<script` nor `<img`, shows the text twice in escaped form, and has a policy with `default-src 'none'`

##### Example: markup in names and errors

- **GIVEN** `<i>x</i>` as the file name, the language, the model, a label, an original, a translation, a number and the text of an error
- **WHEN** the file is made
- **THEN** it does not contain `<i>`, shows each of them as text, and has `translate="no"` and `notranslate`

##### Example: a password in the address

- **GIVEN** `http://user:secret@127.0.0.1:1/v1` as the address of oMLX, and no server there
- **WHEN** a request fails
- **THEN** the error names `http://127.0.0.1:1` and not the password
