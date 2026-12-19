# Configured Ruby declaration coverage — complete

Completed 2026-12-19 as a local Porting-engine extension. No TypeScript inventory
row, vendored reference or dependency pin changes. The upstream reference remains
yogthos/chiasmus v0.1.40 (`e3e8aa54d200f97507514d205b3bfb156aa70150`).

## Behavior

Configured Ruby inventories now preserve setter/operator spellings, lexical
namespace ownership, singleton versus instance methods (`Owner.name` versus
`Owner#name`), and physical occurrences of repeated declarations. Occurrence
suffixes are in both names and IDs because downstream manifests rebuild IDs
from names. Namespace reopenings and conditional definitions no longer disappear
through deduplication. Legacy/default extractor APIs retain their old projection.

Literal `module_eval`/`class_eval` strings and heredocs are parsed, never executed.
Nested bodies retain original physical source bytes/lines through dedentation,
escape decoding and nested eval. Filename/line arguments cannot rewrite origin
locations. Literal nesting is bounded at eight levels. Computed source, unknown
receivers, unsupported escapes/interpolation and invalid embedded Ruby fail closed.
Static eval blocks use their declared receiver. Relative receiver lookup respects
known lexical/global declarations and eigenclass constants have distinct scope.

The generated Racc source has two method-body call-selector interpolations. A
conservative static-symbol proof accepts prior assignments on every supported
normal path (direct assignment, complete branches or begin/rescue paths), and
only an explicit parenthesized call selector within a method body may project.
The `chiasmus.native.ruby.source` v1 provider retains located
`ruby_eval_symbol_interpolation` diagnostics; no runtime branch is selected.
All other source-provider limitations remain strict failures. This is source
inventory evidence, not a Ruby interpreter or typed callable-signature claim.

## Verification

- Ten focused cases cover setter receivers/operators, class/instance identity,
  repeated definitions, legacy compatibility, Racc-like nested bodies and physical
  spans, escaped Unicode/string forms, eval block ownership, dynamic/syntax/depth
  failures, lexical receivers, eigenclass bindings, optional branches and multiline
  interpolation/dedent overlap.
- Seven configured native CLI cases pass with full namespace/constant occurrence
  assertions and strict source-error behavior.
- The actual pinned lrama generated parser yields 164 declarations: four modules,
  18 constants, three classes and 139 methods. Its only source-projection diagnostics
  are the two Racc selectors at physical lines 283 and 345. Constructor line 662
  and reduction line 1301 are preserved.
- `make lint`: 273 files; `make test`: 1,866 examples, zero failures/errors,
  two pending (environment-dependent XDG Python grammar and unavailable LLM key).
  `make test-porting`: boundary checks and 125 specs pass. Unchanged TypeScript
  inventory passes 867 rows with the effective tree-sitter backend.

The initial isolated checkout lacked pinned reference fixtures; local submodule
initialization restored them without changing gitlinks. The original local
Crystal grammar was stale, so gates use the verified Porting v0.1.3 grammar bundle.
The syntax-span fixture previously used a now-valid block-shorthand setter;
removing its RHS keeps the same error-location assertions meaningful. An existing
watcher call-edge assertion failed in earlier full runs; focused checks and the
final complete run pass without changing that assertion or watcher source.

## Integration

The sibling Porting app must pin this exact engine commit and rebuild its full
backend. Its new CLI fixture must retain nine method occurrences, nested literal
definitions and a complete strict import for separate receiver identities.
The lrama migration replays every original regex declaration occurrence and uses
reviewed full working copies to preserve collapsed missing-only source/test rows.
No broad parity completion or release publication is claimed by this engine fix.
