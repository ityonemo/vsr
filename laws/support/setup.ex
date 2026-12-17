defmodule Vsr.Laws.Setup do
  @moduledoc """
  Declarations every VSR laws group needs. Call `declarations/0` at the top
  of a `laws` block.

  ## Dynamic calls

  `VsrServer` calls its implementation module's callbacks by name
  (`state.module.handle_commit(...)`). Lynx resolves such calls only to
  declared functions, so each callback of `Vsr.LawKv` is declared.

  ## Cut-offs

  Lynx translates every function the program can reach. These are reachable
  in principle but never in a law: error-message formatting, deprecation
  warnings, and the parts of `Enum` for enumerables other than lists and maps.
  A cut-off function raises `Lynx.Exception.exhausted` if it is ever reached,
  which fails the law, so cutting it off cannot make a law pass that should
  fail.
  """

  @doc "The dynamic callbacks of `Vsr.LawKv` and the cut-offs."
  defmacro declarations do
    quote do
      require Vsr.Laws.Setup

      dynamic &Vsr.LawKv.init/1
      dynamic &Vsr.LawKv.handle_call/3
      dynamic &Vsr.LawKv.handle_cast/2
      dynamic &Vsr.LawKv.handle_info/2
      dynamic &Vsr.LawKv.handle_continue/2
      dynamic &Vsr.LawKv.terminate/2
      dynamic &Vsr.LawKv.code_change/3
      dynamic &Vsr.LawKv.handle_commit/2
      dynamic &Vsr.LawKv.send_vsr/3
      dynamic &Vsr.LawKv.send_reply/3
      dynamic &Vsr.LawKv.get_state/1
      dynamic &Vsr.LawKv.set_state/2
      dynamic &Vsr.LawKv.log_append/2
      dynamic &Vsr.LawKv.log_fetch/2
      dynamic &Vsr.LawKv.log_get_all/1
      dynamic &Vsr.LawKv.log_get_from/2
      dynamic &Vsr.LawKv.log_length/1
      dynamic &Vsr.LawKv.log_replace/2
      dynamic &Vsr.LawKv.persist_state/2
      dynamic &Vsr.LawKv.load_state/1

      Vsr.Laws.Setup.cutoffs()
    end
  end

  @doc """
  The cut-offs alone, for laws over `Vsr.Replica`, which call no callback
  but `handle_commit/2`.
  """
  defmacro cutoffs do
    quote do
      # Only lists and maps are ever enumerated. Enumerating a MapSet through
      # Enum would make the modules Enum and MapSet depend on each other,
      # which Lynx cannot translate.
      cutoff_impls Enumerable, except: [List, Map]
      cutoff Range
      # Enum's general slicing, reached only for enumerables that are not lists.
      cutoff &Enum.slice_count_and_fun/2

      # Formatting terms, only reached when building error messages.
      cutoff &Kernel.inspect/1
      cutoff &Kernel.inspect/2
      cutoff String.Chars

      # Deprecation warnings from the standard library.
      cutoff &IO.warn/1

      # Logging an unexpected message (the default `handle_info/2` that
      # `use VsrServer` defines). Laws send no unexpected messages.
      cutoff &:logger.error/2

      # Building raised errors. A raise fails the law either way.
      cutoff &RuntimeError.exception/1
      cutoff &ArgumentError.exception/1
      cutoff &KeyError.exception/1
      cutoff &Enum.EmptyError.exception/1
      cutoff &Enum.OutOfBoundsError.exception/1
      # Raised only when a protocol is called on a type it does not support.
      cutoff &Protocol.UndefinedError.exception/1
    end
  end
end
