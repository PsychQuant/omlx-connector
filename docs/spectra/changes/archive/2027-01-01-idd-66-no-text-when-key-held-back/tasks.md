## 1. Fix

- [x] 1.1 One test for every new example of "Nothing is sent unencrypted in place of the key", with its marker comment; verification: they fail on the code before this change.
- [x] 1.2 A call stops before the request when the key may not be sent, and a redirect does not give up encryption; verification: tests of 1.1.
- [x] 1.3 The explanation after a 401 that could no longer appear is removed ("A refused request says what to do", "The key goes only to the configured address"), and "Messages do not contain the key" covers the new message; verification: the tests of these requirements pass.
- [x] 1.4 README, PRIVACY.md, CLAUDE.md and CHANGELOG.md say the same; verification: content review.
