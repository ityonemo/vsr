defmodule Maelstrom.Message.ClientReply do
  @moduledoc """
  A REPLY (`Vsr.Message.Reply`) on its way to a client proxy hosted by another
  node.

  Client proxies for Maelstrom clients live on Maelstrom nodes (see
  `MaelstromKv`), so the primary's REPLY travels node to node. The envelope's
  `dest` names the node; `client_id` names the proxy there. The result is an
  Erlang term, carried as base64 of its external term format.
  """

  alias Vsr.Message.Reply

  @type t :: %__MODULE__{
          type: :client_reply,
          client_id: term(),
          view: non_neg_integer(),
          request_number: pos_integer(),
          result: String.t()
        }

  @enforce_keys [:client_id, :view, :request_number, :result]
  defstruct @enforce_keys ++ [type: :client_reply]

  @doc "Wraps a REPLY for the proxy with `client_id`."
  def new(client_id, %Reply{} = reply) do
    %__MODULE__{
      client_id: client_id,
      view: reply.view,
      request_number: reply.request_number,
      result: reply.result |> :erlang.term_to_binary() |> Base.encode64()
    }
  end

  @doc "The REPLY carried."
  def reply(%__MODULE__{} = client_reply) do
    %Reply{
      view: client_reply.view,
      request_number: client_reply.request_number,
      result: client_reply.result |> Base.decode64!() |> :erlang.binary_to_term()
    }
  end

  defimpl JSON.Encoder do
    def encode(client_reply, opts) do
      client_reply
      |> Map.from_struct()
      |> JSON.Encoder.encode(opts)
    end
  end
end
