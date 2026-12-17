defmodule Vsr.Laws.Client do
  @moduledoc """
  A VSR client for Lynx laws (SPECIFICATION.md §5.7).

  Its argument names the server it sends requests to. At init it installs
  the peer map on every server, so that the replicas can address each other
  before any request reaches them. Each turn it sends one request, chosen
  among every alternative:

    * a write of `:x` or of `:y` to the key `:k`
    * a read of `:k`
    * a re-send of its previous request, with the same request number, as a
      client does when it gets no timely reply (only after a first request)

  It sends REQUEST to `:r0`, the primary of view 0, and records the result of
  every REPLY it receives as `{request_number, operation, result}`, which the laws
  compare against the committed log.
  """

  use Lynx.Client

  alias Vsr.LawKv
  alias Vsr.Message.Request

  def init(servers, target) do
    Enum.each(servers, fn {_name, pid} -> :ok = LawKv.install_peers(pid, servers) end)

    %{
      server: Map.fetch!(servers, target),
      request_number: 0,
      last: nil,
      replies: []
    }
  end

  def turn(client) do
    choices do
      :write_x -> {:ok, request(client, {:write, :k, :x})}
      :write_y -> {:ok, request(client, {:write, :k, :y})}
      :read -> {:ok, request(client, {:read, :k})}
      :resend when client.last != nil -> {:ok, resend(client)}
    end
  end

  defp request(client, operation) do
    request_number = client.request_number + 1
    send_request(%{client | request_number: request_number, last: operation})
  end

  defp resend(client), do: send_request(client)

  defp send_request(client) do
    request = %Request{
      operation: client.last,
      client_id: self(),
      request_number: client.request_number
    }

    reply = LawKv.request(client.server, request)
    %{client | replies: [{client.request_number, client.last, reply.result} | client.replies]}
  end
end
