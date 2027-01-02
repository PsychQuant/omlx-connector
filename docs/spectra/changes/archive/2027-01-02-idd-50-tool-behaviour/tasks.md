## 1. Change

- [x] 1.1 The choice of a model ("The server chooses a model for text"); verification: a table of lists, and a server with only an OCR model.
- [x] 1.2 Denied categories ("A denied category is no answer"); verification: replies in six languages, and replies with a denial elsewhere.
- [x] 1.3 The output file ("The output file is new and private", "The reply to a file call holds no content"); verification: a close that fails, a file that was replaced, and a late cancellation.
- [x] 1.4 The field for the key ("The key comes from OMLX_TOKEN or from oMLX"); verification: a test of the manifest and of an empty field.
- [x] 1.5 `--call` ("One tool can be called by hand"); verification: `scripts/tests/call.test.sh`.
- [x] 1.6 README.md, `mcpb/PRIVACY.md`, CLAUDE.md and CHANGELOG.md; verification: content review.
