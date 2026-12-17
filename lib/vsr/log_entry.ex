defmodule Vsr.LogEntry do
  @moduledoc """
  A single entry in the VSR log: the client's request (SPECIFICATION.md §3)
  and the viewstamp it was assigned.

  - view: The view in which the op-number was assigned
  - op_number: The operation number (position in the log)
  - operation, client_id, request_number: the REQUEST `op, c, s`
  """

  @derive JSON.Encoder
  @enforce_keys [:view, :op_number, :operation, :client_id, :request_number]
  defstruct @enforce_keys

  @type t :: %__MODULE__{
          view: non_neg_integer(),
          op_number: non_neg_integer(),
          operation: term(),
          client_id: term(),
          request_number: non_neg_integer()
        }
end
