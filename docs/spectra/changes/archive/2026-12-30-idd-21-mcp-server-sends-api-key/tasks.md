## 1. Tests

- [x] 1.1 `AuthTokenTests.swift` has one test for every example of the four requirements, each with its marker comment; verification: the tests fail before the change to `Sources/` and pass after it.
- [x] 1.2 The fake server in `RedirectGateTests.swift` records the request headers; verification: the existing redirect tests still pass.

## 2. The key

- [x] 2.1 `OmlxConfig.resolveAuthToken` reads the key ("The key comes from OMLX_TOKEN"), and `main.swift` uses it at startup; verification: tests of 1.1, and a start of the built binary with a value that has a line break inside, which ends with status 2.
- [x] 2.2 `OmlxClient` and `RedirectGate` send the key only where "The key goes only to the configured address" allows it; verification: tests of 1.1.
- [x] 2.3 A 401 is reported as in "A refused request says what to do", and error text is cleaned as in "Messages do not contain the key"; verification: tests of 1.1.

## 3. Documentation

- [x] 3.1 `--help`, README.md, CLAUDE.md, mcpb/PRIVACY.md and CHANGELOG.md describe the variable, where the key goes, and the alternative in oMLX; verification: content review against the spec.

## 4. Check against a real oMLX

- [x] 4.1 `--ping` with the built binary against the oMLX on this Mac, which requires a key: once without a key, once with a wrong key, once with the right one; verification: the first two print the messages of the spec, the third lists the models.
