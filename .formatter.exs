# Used by "mix format"
[
  inputs: ["{mix,.formatter}.exs", "{config,lib,test,maelstrom-adapter,laws}/**/*.{ex,exs}"],
  # The Lynx macros of `laws/`, as Lynx's own formatter exports them. Lynx is
  # only a dependency in the `lynx` environment, so they are listed here.
  locals_without_parens: [
    law: 2,
    laws: 2,
    server_law: 2,
    unbounded_server_law: 2,
    termination_suffix: 2,
    termination_suffix: 3,
    dynamic: 1,
    cutoff: 1,
    cutoff_impls: 1,
    cutoff_impls: 2,
    prelude: 1,
    postlude: 1
  ]
]
