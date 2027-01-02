# answer-to-category Specification

## Purpose

How `local_classify` reads the reply of the model as one of the categories.

### Limits

- The server looks for words that deny something directly next to the category. It does not understand the sentence. So `Spam ist das nicht` and `這封信與垃圾郵件無關` still name their category.
- In a language without spaces, a category of one character is also found inside other words, as `是` in `總是`. The description of the tool says to use longer ones.

## Requirements

### Requirement: A denied category is no answer

When the reply is not just a category, and it denies the one category that it names each time it names it, the server SHALL answer with no category and `matched: false`. A category is denied when a word such as `not`, `no`, `isn't`, `nicht`, `不是` or `沒有` stands directly before it, with nothing but words such as `a`, `the` or `think that this is` between them, or when a denial such as `is not`, `: no`, `ではない` or `이 아닙니다` directly follows it. A denial of something else, or one that is part of the category, SHALL NOT count.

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

#### Scenario: The denial is about something else

- **WHEN** the reply names one category, and denies something that is not the category
- **THEN** the category is the answer

##### Example: replies that deny something else

| reply | category |
|---|---|
| `There is no doubt this is spam.` | `spam` |
| `The app doesn't start → bug` | `bug` |
| `差不多是垃圾郵件` | `垃圾郵件` |

<!-- @trace
source: idd-50-tool-behaviour
updated: 2027-01-02
code:
  - Sources/OmlxConnectorMCP/Server.swift
tests:
  - Tests/OmlxConnectorMCPTests/MatchCategoryTests.swift
-->
