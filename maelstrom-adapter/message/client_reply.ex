defmodule Maelstrom.Message.ClientReply do
  @moduledoc """
  A message for a client proxy hosted by another node: a REPLY
  (`Vsr.Message.Reply`) or a `Vsr.Message.RequestNumber`.

  Client proxies for Maelstrom clients live on Maelstrom nodes (see
  `MaelstromKv`), so messages for them travel node to node. The envelope's
  `dest` names the node; `client_id` names the proxy there. The message holds
  Erlang terms, so it is carried as base64 of its external term format.
  """

  @type t :: %__MODULE__{
          type: :client_reply,
          client_id: term(),
          message: Vsr.Message.Reply.t() | Vsr.Message.RequestNumber.t()
        }

  @enforce_keys [:client_id, :message]
  defstruct @enforce_keys ++ [type: :client_reply]

  @doc "Decodes the message carried, after `Maelstrom.Message.from_json_map/1`."
  def decode(%__MODULE__{message: encoded} = client_reply) when is_binary(encoded),
    do: %{client_reply | message: encoded |> Base.decode64!() |> :erlang.binary_to_term()}

  defimpl JSON.Encoder do
    def encode(client_reply, opts) do
      client_reply
      |> Map.from_struct()
      |> Map.update!(:message, &(&1 |> :erlang.term_to_binary() |> Base.encode64()))
      |> JSON.Encoder.encode(opts)
    end
  end
end
