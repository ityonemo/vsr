defmodule Vsr.Message do
  @moduledoc """
  VSR protocol message definitions.

  All VSR protocol messages are defined as structs to provide
  type safety and clear documentation of the protocol.
  """

  # Client Messages
  defmodule Request do
    @moduledoc """
    REQUEST `op, c, s` (SPECIFICATION.md §4), from a client to the primary:
    the operation, the client id, and the client's request number.

    The client id is also where replies go: the replica passes it to
    `c:VsrServer.send_reply/3`.
    """
    @enforce_keys [:operation, :client_id, :request_number]
    defstruct @enforce_keys
  end

  defmodule Reply do
    @moduledoc """
    REPLY `v, s, x` (SPECIFICATION.md §4), from the primary to a client: the
    view, the request number, and the result.
    """
    @enforce_keys [:view, :request_number, :result]
    defstruct @enforce_keys

    @type t :: %__MODULE__{view: non_neg_integer(), request_number: pos_integer(), result: term()}
  end

  defmodule GetRequestNumber do
    @moduledoc """
    Sent by a client that restarts to every replica, to fetch its latest
    request number (SPECIFICATION.md §8.1). The paper does not name the
    messages of this exchange; this one and `RequestNumber` are this
    implementation's.
    """
    @enforce_keys [:client_id]
    defstruct @enforce_keys
  end

  defmodule RequestNumber do
    @moduledoc """
    A replica's answer to `GetRequestNumber`: the latest request number its
    client table records for the client, 0 if none, and the replica's node id.
    """
    @enforce_keys [:replica, :request_number]
    defstruct @enforce_keys

    @type t :: %__MODULE__{replica: term(), request_number: non_neg_integer()}
  end

  # Normal Operation Messages
  defmodule Prepare do
    @moduledoc """
    PREPARE `v, m, n, k` sent by the primary to backups. The client's REQUEST
    `m` is carried as its three fields `operation`, `client_id` and
    `request_number`.
    """
    defstruct [:view, :op_number, :operation, :client_id, :request_number, :commit_number]
  end

  defmodule PrepareOk do
    @moduledoc "PREPARE-OK response sent by backups to primary"
    defstruct [:view, :op_number, :replica]
  end

  defmodule Commit do
    @moduledoc "COMMIT message sent by primary to backups"
    defstruct [:view, :commit_number]
  end

  # View Change Messages
  defmodule StartViewChange do
    @moduledoc "START-VIEW-CHANGE message to initiate view change"
    defstruct [:view, :replica]
  end

  defmodule DoViewChange do
    @moduledoc "DO-VIEW-CHANGE message sent to new primary"
    defstruct [:view, :log, :last_normal_view, :op_number, :commit_number, :from]
  end

  defmodule StartView do
    @moduledoc "START-VIEW message from new primary to all replicas"
    defstruct [:view, :log, :op_number, :commit_number]
  end

  # State Transfer Messages
  defmodule GetState do
    @moduledoc "GET-STATE request for state transfer"
    defstruct [:view, :op_number, :sender]
  end

  defmodule NewState do
    @moduledoc "NEW-STATE response containing replica state"
    defstruct [:view, :log, :op_number, :commit_number, :leader_id]
  end
end
