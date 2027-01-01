# About this branch

This is LeXtudio's build of the [Pascal Language Server](https://github.com/genericptr/pascal-language-server), for
[opendevelop-pascal](https://github.com/lextudio/opendevelop-pascal). It is the `trunk` of upstream at `23290450` with pull requests that
are still open there, and changes of our own. The license is the same as upstream's: GPL, version 3 or later ([COPYING](COPYING)).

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

## Our own changes

- A client that announces clangd's `textDocument.inactiveRegionsCapabilities` gets the code that `{$IFDEF}` leaves out as clangd's
  [`textDocument/inactiveRegions`](https://clangd.llvm.org/extensions#inactive-regions), with the positions of the protocol. Other clients
  get `pasls.inactiveRegions` as before.
- Without the setting `program`, the projects (`.lpi`) in the opened folder and in the folders directly in it are read.
- The compiler options of a project are read. Before, they were looked for in the wrong place of the `.lpi` file, so its unit and include
  paths had no effect.
- A Pascal front end of its own, [pascal-frontend](https://github.com/lextudio/pascal-frontend) (MIT License, a submodule in
  `src/pascal-frontend`), answers all requests. It is complete for broken code too: an error, or a unit
  that is missing, does not stop the answers for the rest. The initialization option `useCodeTools` (default `false`) gives the work back
  to CodeTools, the code engine of Lazarus, except for formatting and folding. The front end reads the projects and packages
  itself, and reads them again when they change; CodeTools then only keeps the texts of the open files. What is different from CodeTools:
  - While no message waits, the units that an open file uses are read, so that the first answer does not have to.
  - Completion, signature help, hover, declaration, definition, implementation, highlights, references, rename, call hierarchy and
    workspace symbols. An include file is understood as a part of its unit. A unit that no search path has is looked for in the sources
    of Lazarus and Free Pascal.
  - Rename also changes the methods that override the one at the cursor, and refuses names of the compiler, of units, and those declared
    in the sources of Lazarus and Free Pascal if they are not in the project.
  - The names of `MacOSAll` and `CocoaAll` and the classes, protocols and categories of Objective-C are known.
  - `pasls.completeCode`, `pasls.removeEmptyMethods`, `pasls.removeUnusedUnits` and `pasls.invertAssignment` send one change with all
    edits. An empty method stays if the form or another unit names it, and a unit stays if it can have an effect that its names do not
    show, such as an `initialization`.
    `pasls.completeCode` adds the methods that the interfaces of a class ask for, except those of `IUnknown`.
  - The inactive regions.
  - `textDocument/formatting` and `textDocument/rangeFormatting`. Only white space changes, in the style that the file has already, and
    parts that are not valid stay as they are. They work on the text in the editor, not on the file, and answer with the lines that change.
    With the initialization option `formattingConfig`, which names a settings file of the Jedi Code Formatter such as the
    `jcfsettings.cfg` of Lazarus, that formatter does the work, as it does for `pasls.formatCode`. It leaves a text that it cannot parse
    as it is, and a message says why.
  - `textDocument/documentSymbol`, also while the code is broken. What comes from an include file is not listed.
  - `textDocument/foldingRange`.
  - The syntax check (`checkSyntax`): all errors of a file instead of the first one, also after each change and not only when a file is
    opened or saved. An error in an include file is shown at its directive, and in the include file itself when that is open. Include files
    and resources that cannot be found are not reported.
- A text that was changed in the editor is not replaced by the file on the disk when another file includes it.
- `-d` and `-u` in the custom options of a project or package are defines of its sources. Only the default build mode is read.

## Build

The front end is a submodule: clone with `git clone --recurse-submodules`, or run `git submodule update --init` afterwards. The rest is as
upstream describes it.

## Packages

[`release.ps1`](release.ps1) builds `pasls` for the machine it runs on and packs it with its license and a note about its source code;
with `-Source` it packs the source code, with the parts of Lazarus that are compiled into `pasls`. The workflow "Package pasls" does the
same for Windows and Linux. All files of a release come from one commit and one tag of Lazarus, and are published together.

## Pull requests that are not in this branch

| Pull request | Why |
|---|---|
| [#166](https://github.com/genericptr/pascal-language-server/pull/166), [#172](https://github.com/genericptr/pascal-language-server/pull/172), [#173](https://github.com/genericptr/pascal-language-server/pull/173) | They need the development version of Free Pascal to be effective, and #166 reports keywords such as `public` as unknown, as its author says. |
| [#171](https://github.com/genericptr/pascal-language-server/pull/171) | A draft that changes how messages are read |
| [#156](https://github.com/genericptr/pascal-language-server/pull/156) | Large, and in conflict with `trunk`. opendevelop-pascal passes the folders of the LCL itself. |
| [#182](https://github.com/genericptr/pascal-language-server/pull/182) | Only for the client for VS Code |
