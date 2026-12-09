# Comments and doc comments

Comments in this repository are written for someone who has the code and the public docs (`docs/dev/`,
`docs/guide/`, `sdk/docs/`) and nothing else.

## What a comment says

- **Why, not what.** The constraint, the FL behaviour being worked around, the invariant kept, the failure prevented.
  Code that reads plainly gets no comment.
- **Self-contained.** A comment never leans on a document that is not in the public docs. Write the fact itself in
  a sentence or two, or link a public page.
- **Timeless and neutral.** No dates, people, stages, task numbers, decision IDs or "checked in FL on …". Say what
  holds, not how it was found.
- **Short.** As long as the content needs and no longer.

## Where comments go

| Where | Style |
|---|---|
| Top of every source file | A short comment saying what the file is responsible for: `//` lines in C, Objective-C and Swift, a docstring in Python, a usage block after the shebang in shell scripts, `#` lines in Makefiles. |
| Declarations in headers (`sdk/include/`, `platform/**/*.h`, `mods/**/*.h`) | `///` directly above every exported function, type, constant and macro. Say what it returns on failure, who owns what, and which thread may call it. |
| Swift | `///` on types and members that other files use. |
| Python | Docstrings on modules, classes and functions that other modules use; a module that holds one class may describe it in the module's docstring. |
| Implementation files | Plain `//` (or `#`) comments. |

Struct fields and enum values take a `///` line above them, or a trailing `///<` when a few words say it. The file's
header comment uses `//`, never `///`, so tools don't attach it to the first declaration.

## FL internals

Name FL's classes, methods and fields (`TEventEditForm.FormCreate`, `TComponent.Tag`) and explain the layouts the code
relies on. Raw addresses belong in the anchors files (`platform/anchors/<build>.json`,
`mods/<id>/anchors/<build>.json`), not in comments. A field offset written in code gets a comment naming the field.

## Markers

- `TODO(area): what and why` for a real, actionable follow-up. No `FIXME`, `HACK`, `XXX` or private tags.
- No commented-out code; git keeps the history.

## Example

```objc
// Before
// Skip the first entry (design notes 7.2, checked in FL on the night of the 5th).

// After
// FL's history always starts with its "Last reset" entry, which no mod action owns.
```
