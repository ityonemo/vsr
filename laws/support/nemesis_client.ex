defmodule Vsr.Laws.NemesisClient do
  @moduledoc """
  A client that also acts as the nemesis, for laws with view changes.

  Its argument lists the backups whose timers it may fire. Each turn it
  either sends a write to `:r0` (the primary of view 0), or fires the
  primary-inactivity timeout of one backup. Firing it delivers the timer's
  message to that replica at an arbitrary point of the run, as a timer that
  expires early would (CONFORMANCE.md §0.2, "Clocks and timers"). Replicas
  are started with their timers at `:infinity`, so this is the only way a
  view change starts.

  A request whose primary is replaced may never be answered, so requests
  wait with a timeout. Lynx lets the timeout expire at any point. A client
  that gives up records no reply.
  """

  use Lynx.Client

  alias Vsr.LawKv

  def init(servers, backups) do
    Enum.each(servers, fn {_name, pid} -> :ok = LawKv.install_peers(pid, servers) end)

    %{
      servers: servers,
      backups: backups,
      request_number: 0,
      replies: []
    }
  end

  def turn(client) do
    choices do
      :write_x -> {:ok, write(client, :x)}
      :write_y -> {:ok, write(client, :y)}
      :timeout -> {:ok, fire_timeout(client, Lynx.Client.choose(client.backups))}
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

  defp fire_timeout(client, backup) do
    send(Map.fetch!(client.servers, backup), :"$vsr_primary_inactivity_timeout")
    client
  end
end
