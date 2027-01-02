# server-command-line Specification

## Purpose

What `OmlxConnectorMCP` does when it is started by hand and not by an MCP client.

## Requirements

### Requirement: One tool can be called by hand

With `--call`, the name of a tool and its arguments as one JSON object, the program SHALL run that tool with the same code as a call over MCP, print its reply and end with status 0. Without arguments the object is empty, and with `-` it is read from the input. When the tool fails, the program SHALL write the error to stderr and end with status 1. When the arguments cannot be used, it SHALL end with status 2. Everything after `--call` belongs to the tool and SHALL NOT be read as an option of the program.

#### Scenario: A tool is called by hand

- **WHEN** the program is started with `--call`
- **THEN** it prints what the tool would have replied, and ends

##### Example: what is printed

| arguments | output | status |
|---|---|---|
| `--call local_complete '{"prompt":"hi"}'` | JSON with the text | 0 |
| `--call local_complete -`, with the object in the input | JSON with the text | 0 |
| `--call nope` | `Unknown tool: nope` | 1 |
| `--call local_complete '[1]'` | `not a JSON object` | 2 |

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