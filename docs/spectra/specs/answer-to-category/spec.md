# answer-to-category Specification

## Purpose

How `local_classify` reads the reply of the model as one of the categories.

### Limits

- The server looks for words that deny something. It does not understand the sentence. So a reply such as `I cannot rule out spam` has no category either.
- In a language without spaces, a category of one character is also found inside other words, as `是` in `總是`. The description of the tool says to use longer ones.

## Requirements

### Requirement: A denied category is no answer

When the reply is not just a category, and the one category that it names stands in a clause that denies it, the server SHALL answer with no category and `matched: false`. A clause denies a category when a word such as `not`, `no`, `isn't`, `nicht`, `不` or `沒` comes before it, or, in Japanese and Korean, when a denial such as `ではない` or `이 아닙니다` follows it. A denial in another clause, or one that is part of the category, SHALL NOT count.

#### Scenario: The model denies a category

- **WHEN** the reply names only a category that it denies
- **THEN** there is no category

##### Example: replies that deny one

| reply | categories | category |
|---|---|---|
| `Not a question, these are complaints.` | `complaint`, `question`, `praise` | none |
| `不是` | `是`, `否` | none |
| `これはスパムではない` | `スパム`, `普通` | none |
| `No, this is a question` | `question`, `praise` | `question` |
| `Category: not spam` | `spam`, `not spam` | `not spam` |

<!-- @trace
source: idd-50-tool-behaviour
updated: 2027-01-02
code:
  - .spectra.yaml
  - mine/specs/answer-to-category/spec.md
  - mine/specs/file-delegation/spec.md
  - mine/specs/server-model-choice/spec.md
  - mine/tasks.md
  - mine/proposal.md
  - mine/specs/server-command-line/spec.md
  - mine/specs/server-credential/spec.md
-->