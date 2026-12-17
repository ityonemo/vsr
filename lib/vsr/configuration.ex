defmodule Vsr.Configuration do
  @moduledoc """
  The configuration of a replica group (SPECIFICATION.md §2): the replicas'
  node ids in one order that replicas and clients all compute, so that they
  agree on the primary of every view.
  """

  @doc """
  The primary of `view`, `configuration[view mod n]`, where the
  configuration is the node ids sorted in Erlang term order.
  """
  def primary(node_ids, view) when is_integer(view) and view >= 0 do
    sorted = Enum.sort(node_ids)
    sorted |> Enum.drop(rem(view, length(sorted))) |> hd()
  end
end
