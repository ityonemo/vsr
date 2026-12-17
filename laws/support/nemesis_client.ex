defmodule Vsr.Laws.NemesisClient do
  @moduledoc """
  A client that also acts as the nemesis, for laws with view changes and
  restarts.

  Its argument is a keyword list:

    * `:timeouts` — the replicas whose primary-inactivity timeout it may fire
    * `:restarts` — the replicas it may crash and restart
    * `:writes` — whether it sends writes (default `true`)

  Each turn it does one of:

    * send a write of `:x` or `:y` to the key `:k`, to `:r0` (the primary of
      view 0; a later primary gets it forwarded)
    * fire the primary-inactivity timeout of one replica in `:timeouts`. This
      delivers the timer's message at an arbitrary point of the run, as a
      timer that expires early would (CONFORMANCE.md §0.2, "Clocks and
      timers"). Replicas are started with their timers at `:infinity`, so
      this is the only way a view change starts.
    * crash and restart one replica in `:restarts`, from its disk
      (`Vsr.Laws.RefinedServer`, "Restarts")

  A request whose primary is replaced or restarted may never be answered, so
  requests wait with a timeout. Lynx lets the timeout expire at any point. A
  client that gives up records no reply.
  """

  use Lynx.Client

  alias Vsr.LawKv

  def init(servers, opts) do
    Enum.each(servers, fn {_name, pid} -> :ok = LawKv.install_peers(pid, servers) end)

    %{
      servers: servers,
      timeouts: Keyword.get(opts, :timeouts, []),
      restarts: Keyword.get(opts, :restarts, []),
      writes: Keyword.get(opts, :writes, true),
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
    end
  end

  defp write(client, value) do
    request_number = client.request_number + 1
    client = %{client | request_number: request_number}

    try do
      reply =
        LawKv.request(
          Map.fetch!(client.servers, :r0),
          self(),
          request_number,
          {:write, :k, value},
          1000
        )

      %{client | replies: [{request_number, reply} | client.replies]}
    catch
      :exit, _ -> client
    end
  end

  defp signal(client, replicas, kind) do
    message =
      case kind do
        :timeout -> :"$vsr_primary_inactivity_timeout"
        :restart -> :law_restart
      end

    send(Map.fetch!(client.servers, Lynx.Client.choose(replicas)), message)
    client
  end
end
