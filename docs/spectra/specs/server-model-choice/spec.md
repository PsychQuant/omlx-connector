# server-model-choice Specification

## Purpose

Which model a tool uses when neither the call nor `OMLX_MODEL` names one.

## Requirements

### Requirement: The server chooses a model for text

When the call and `OMLX_MODEL` name no model, the server SHALL choose one from the list of oMLX that is for text. A model SHALL NOT count as one for text when oMLX hides it, when its type is neither `llm` nor `vlm` nor missing, or when its name or the type in its files contains `ocr`. Among the others a loaded and marked one comes first, then a loaded one, then a marked one, then the first in the list. A marked one is a favorite or pinned in oMLX. The server SHALL keep the choice until it ends.

#### Scenario: Nobody names a model

- **WHEN** a tool is called without a model and `OMLX_MODEL` is not set
- **THEN** the server uses the first model in that order

##### Example: which one is chosen

| models | chosen |
|---|---|
| OCR (loaded, marked), speech (loaded), hidden (loaded), A, B (loaded) | B |
| A (loaded), B (loaded, marked) | B |
| A, B (marked) | B |
| A (loaded), B (marked) | A |
| A, B | A |

#### Scenario: No model is for text

- **WHEN** none of the models is for text
- **THEN** the call fails and says to name a model or set `OMLX_MODEL`, and no text is sent

##### Example: only an OCR model

- **GIVEN** a server that lists one loaded model with the type `deepseekocr_2` in its files
- **WHEN** a completion is requested without a model
- **THEN** the error contains `OMLX_MODEL`, and the server received the request for the list only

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