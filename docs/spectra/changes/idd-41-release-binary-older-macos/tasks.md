## 1. Connect the spec to the existing tests

- [x] 1.1 Every example of "The check accepts only listed required libraries", "The check refuses other search paths" and "The check starts the binary without the Swift compatibility libraries" names the case that tests it, through a marker comment in `scripts/tests/check-release-binary.test.sh`; verification: the script prints `ok` for its 7 cases, and its diff contains only comment lines.
- [x] 1.2 The examples of "The build links libswiftCompatibilitySpan as optional" and "The build removes the search paths of the build machine" name the step that tests them, through a marker comment in `.github/workflows/older-macos.yml`; verification: the diff contains only comment lines, and the file is valid YAML.

## 2. Compare the spec with the merged scripts

- [x] 2.1 Each statement about the build and the check agrees with `scripts/build-binary.sh` and `scripts/check-release-binary.sh`; verification: content review of both scripts, and both run on this Mac.
- [x] 2.2 "Packaging stops when the check fails" agrees with `scripts/build-release.sh`; verification: a run of the script in a scratch copy with stand-ins for the build, the signing tool, the notary tool and the bundle tool, in which the check fails and neither the notary tool nor the bundle tool is called.
