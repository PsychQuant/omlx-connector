## 1. Tests

- [x] 1.1 `FileDelegationTests.swift` has one test for every example, each with its marker comment; verification: the tests fail before the change to `Sources/` and pass after it.

## 2. The tools

- [x] 2.1 `TextFile.swift` reads the input and writes the output ("Only readable text files are accepted", "The output file is new and private"); verification: tests of 1.1.
- [x] 2.2 The four file tools take the paths ("A file tool takes a file instead of the text"), and reply without content ("The reply to a file call holds no content"); verification: tests of 1.1, and the existing tests of the text form.

## 3. Descriptions

- [x] 3.1 The tool descriptions, `--help`, the skill, `plugin/CLAUDE.md`, README.md, `mcpb/PRIVACY.md`, the manifests, CLAUDE.md and CHANGELOG.md agree with "Descriptions say what each form protects"; verification: the test of the tool list, and a search of the repository for "never leaves", "never sent" and "never reaches".

## 4. Check against a real oMLX

- [x] 4.1 Each file tool runs once over stdio against the oMLX on this Mac, with an invented text; verification: the output files hold a sensible result, and the replies hold none of it.
