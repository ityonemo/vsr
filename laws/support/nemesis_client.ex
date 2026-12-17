defmodule Vsr.Laws.NemesisClient do
  @moduledoc """
  A client that also acts as the nemesis, for laws with view changes and
  restarts.

  Its argument is a keyword list:

    * `:timeouts` — the replicas whose primary-inactivity timeout it may fire
    * `:restarts` — the replicas it may crash and restart
    * `:writes` — whether it sends writes (default `true`)
    * `:faults` — the replicas whose next incoming message it may drop,
      duplicate or delay (`Vsr.Laws.RefinedServer`, "Network faults")
    * `:targets` — the replicas it may send a write to (default `[:r0, :r1]`,
      the primaries of views 0 and 1)

  Each turn it does one of:

    * send a write of `:x` or `:y` to the key `:k`, to one replica in
      `:targets`. A client sends to the primary it believes current and, with
      no timely reply, to every replica (SPECIFICATION.md §5.7); with a
      network that may lose messages, sending to any one replica is one of
      the ways that goes. Replicas other than the primary ignore it.
    * fire the primary-inactivity timeout of one replica in `:timeouts`. This
      delivers the timer's message at an arbitrary point of the run, as a
      timer that expires early would (CONFORMANCE.md §0.2, "Clocks and
      timers"). Replicas are started with their timers at `:infinity`, so
      this is the only way a view change starts.
    * crash and restart one replica in `:restarts`, from its disk
      (`Vsr.Laws.RefinedServer`, "Restarts")
    * make the network drop, duplicate or delay the next message one replica
      in `:faults` receives

  A request whose primary is replaced or restarted may never be answered, so
  requests wait with a timeout. Lynx lets the timeout expire at any point. A
  client that gives up records no reply.
  """

  use Lynx.Client

  alias Vsr.LawKv
  alias Vsr.Message.Request

  def init(servers, opts) do
    Enum.each(servers, fn {_name, pid} -> :ok = LawKv.install_peers(pid, servers) end)

    %{
      servers: servers,
      timeouts: Keyword.get(opts, :timeouts, []),
      restarts: Keyword.get(opts, :restarts, []),
      faults: Keyword.get(opts, :faults, []),
      writes: Keyword.get(opts, :writes, true),
      targets: Keyword.get(opts, :targets, [:r0, :r1]),
      request_number: 0,
      replies: []
    }
  end

  def turn(client) do
    choices do
      :write_x when client.writes -> {:ok, write(client, :x)}
      :write_y when client.writes -> {:ok, write(client, :y)}
      :timeout when client.timeouts != [] -> {:ok, signal(client, client.timeouts, :timeout)}
      :restart when client.restarts != [] -> {:ok, signal(client, client.restarts, :restart)}
      :fault when client.faults != [] -> {:ok, signal(client, client.faults, :fault)}
    end
  end

  defp write(client, value) do
    request_number = client.request_number + 1
    client = %{client | request_number: request_number}

    try do
      request = %Request{
        operation: {:write, :k, value},
        client_id: self(),
        request_number: request_number
      }

      target = Map.fetch!(client.servers, Lynx.Client.choose(client.targets))
      reply = LawKv.request(target, request, 1000)
      %{client | replies: [{request_number, request.operation, reply.result} | client.replies]}
    catch
      :exit, _ -> client
    end
  end

  defp signal(client, replicas, kind) do
    message =
      case kind do
        :timeout -> :"$vsr_primary_inactivity_timeout"
        :restart -> :law_restart
        :fault -> {:law_fault, Lynx.Client.choose([:drop, :duplicate, :delay])}
      end

    send(Map.fetch!(client.servers, Lynx.Client.choose(replicas)), message)
    client
  end
end
