# About this branch

This is LeXtudio's build of the [Pascal Language Server](https://github.com/genericptr/pascal-language-server), for
[opendevelop-pascal](https://github.com/lextudio/opendevelop-pascal). It is the `trunk` of upstream at `23290450` with pull requests that
are still open there, and one change of our own. The license is the same as upstream's: GPL, version 3 or later ([COPYING](COPYING)).

Everything here is meant to go back to upstream. When upstream takes a change, we drop ours.

## Pull requests of upstream in this branch

| Pull request | What it does |
|---|---|
| [#168](https://github.com/genericptr/pascal-language-server/pull/168) | No access violation when the client does not send its name and version |
| [#167](https://github.com/genericptr/pascal-language-server/pull/167), second commit only | The right file name for errors of the scanner. Its first commit does the same as #168. |
| [#169](https://github.com/genericptr/pascal-language-server/pull/169) | No access violation in the document symbols of an invalid file |
| [#170](https://github.com/genericptr/pascal-language-server/pull/170) | No "In front of code" errors for a name before the start of a unit |
| [#175](https://github.com/genericptr/pascal-language-server/pull/175) | The CI build on Windows and on macOS for Intel |
| [#176](https://github.com/genericptr/pascal-language-server/pull/176) | References are found in the file at the cursor, and unsaved changes are kept |
| [#177](https://github.com/genericptr/pascal-language-server/pull/177) | Call hierarchy |
| [#181](https://github.com/genericptr/pascal-language-server/pull/181) | `$(root)` in `fpcOptions` and `program` |
| [#183](https://github.com/genericptr/pascal-language-server/pull/183) | No search of the whole disk for a workspace folder without a path |

The commits keep their authors and name the commit they were picked from.

## Our own change

- The syntax check accepts `{$R *.lfm}` and other resources without a handler. Before, it reported `No support for resources of type "lfm"`
  in each form unit and stopped there, so that real errors after this line were not reported.

## Pull requests that are not in this branch

| Pull request | Why |
|---|---|
| [#166](https://github.com/genericptr/pascal-language-server/pull/166), [#172](https://github.com/genericptr/pascal-language-server/pull/172), [#173](https://github.com/genericptr/pascal-language-server/pull/173) | They need the development version of Free Pascal to be effective, and #166 reports keywords such as `public` as unknown, as its author says. |
| [#171](https://github.com/genericptr/pascal-language-server/pull/171) | A draft that changes how messages are read |
| [#156](https://github.com/genericptr/pascal-language-server/pull/156) | Large, and in conflict with `trunk`. opendevelop-pascal passes the folders of the LCL itself. |
| [#182](https://github.com/genericptr/pascal-language-server/pull/182) | Only for the client for VS Code |
