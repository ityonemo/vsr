defmodule Vsr.Laws.RecoveringClient do
  @moduledoc """
  A client for Lynx laws that may crash and recover once
  (SPECIFICATION.md §8.1), keeping its client id.

  Its argument names the server it sends requests to. Each turn it does one
  of:

    * send a write of `:x` or of `:y` to the key `:k`
    * restart, once and only after a request: forget its request number,
      fetch the latest from some `f + 1` replicas (GET-REQUEST-NUMBER, any
      two of the three), and continue from the largest answer plus 2, as
      `Vsr.Client` does

  It records every REPLY as `{request_number, operation, result}`. A request
  number reused after recovery would get the recorded reply of the earlier
  request, whose operation may differ, which
  `Vsr.Laws.Properties.replies_match?/2` catches.
  """

  use Lynx.Client

  alias Vsr.LawKv
  alias Vsr.Message.Request

  @quorums [[:r0, :r1], [:r0, :r2], [:r1, :r2]]

  def init(servers, target) do
    Enum.each(servers, fn {_name, pid} -> :ok = LawKv.install_peers(pid, servers) end)

    %{
      servers: servers,
      server: Map.fetch!(servers, target),
      request_number: 0,
      restarted: false,
      replies: []
    }
  end

  def turn(client) do
    choices do
      :write_x -> {:ok, write(client, :x)}
      :write_y -> {:ok, write(client, :y)}
      :restart when not client.restarted and client.request_number > 0 -> {:ok, restart(client)}
    end
  end

  defp write(client, value) do
    request_number = client.request_number + 1
    operation = {:write, :k, value}

    request = %Request{operation: operation, client_id: self(), request_number: request_number}
    reply = LawKv.request(client.server, request)

    %{
      client
      | request_number: request_number,
        replies: [{request_number, operation, reply.result} | client.replies]
    }
  end

  defp restart(client) do
    latest =
      @quorums
      |> Lynx.Client.choose()
      |> Enum.map(&LawKv.request_number(Map.fetch!(client.servers, &1), self()).request_number)
      |> Enum.max()

    # The next request is numbered the largest answer plus 2.
    %{client | request_number: latest + 1, restarted: true}
  end
end
