## 1. Tests

- [x] 1.1 `TranslationTests.swift` has one test for every example, each with its marker comment, and one with random texts for the cutting; verification: they fail before the change to `Sources/` and pass after it.

## 2. The tool

- [x] 2.1 `Translation.swift` divides, translates, compares numbers and writes the page ("A text file becomes one page with both languages", "Problems are marked and do not stop the rest", "Text in the output file is only text"); verification: tests of 1.1.
- [x] 2.2 `local_translate` in `Server.swift`, with a time limit of its own set in `main.swift` ("The reply of a translation holds no content", "A translation gets more time"); verification: tests of 1.1.

## 3. Documentation

- [x] 3.1 The skill, `plugin/CLAUDE.md`, the manifest, README.md, CLAUDE.md and CHANGELOG.md describe the tool; verification: content review.

## 4. Check against a real oMLX

- [x] 4.1 An invented document of several pages is translated over stdio by the oMLX on this Mac; verification: order, numbers and marks in the file, and nothing of the text in the reply.
