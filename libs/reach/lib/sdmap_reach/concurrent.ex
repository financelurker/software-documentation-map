# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapReach.Concurrent do
  @moduledoc """
  What runs beside the rest of a method, read from the attributes
  `parallel` and `waits_for` of its `control_flow`, as the specification's
  "Code that runs in parallel" says, for every reader that tells what
  happens in which order.

  Everything here is a pure function of the graph. `read/1` grows with the
  number of nodes and of the entries in `waits_for`.
  """

  alias SdmapSdk.Element

  @typedoc """
  The nodes whose code runs in `parallel`, the node where the method first
  waits for what a node started (`ends`), and for a node that runs in
  parallel itself the nodes it `follows`.
  """
  @opaque t :: %{
            parallel: MapSet.t(non_neg_integer()),
            ends: %{non_neg_integer() => non_neg_integer()},
            follows: %{non_neg_integer() => [non_neg_integer()]}
          }

  @doc "What runs in parallel in a method, by its `control_flow`."
  @spec read(map() | nil) :: t()
  def read(%{"nodes" => nodes}) when is_list(nodes) do
    marked = for {%{} = node, i} <- Enum.with_index(nodes), marked?(node), do: {node, i}
    parallel = for {%{"parallel" => true}, i} <- marked, into: MapSet.new(), do: i

    {waiting, following} =
      for({%{"waits_for" => on}, i} <- marked, do: {i, on})
      |> Enum.split_with(fn {i, on} -> i in on or i not in parallel end)

    follows = Map.new(following)

    ends =
      Enum.reduce(waiting, %{}, fn {i, on}, ends -> closed(on, follows, ends, i) end)

    %{parallel: parallel, ends: ends, follows: follows}
  end

  def read(_flow), do: %{parallel: MapSet.new(), ends: %{}, follows: %{}}

  @doc "Whether the code that runs at node `i` runs beside the method."
  @spec parallel?(t(), non_neg_integer() | :none) :: boolean()
  def parallel?(parallel, i), do: i in parallel.parallel

  @doc """
  The node where the method first waits for what node `i` started, or `nil`
  if it does not.
  """
  @spec ends(t(), non_neg_integer() | :none) :: non_neg_integer() | nil
  def ends(parallel, i), do: parallel.ends[i]

  @doc """
  The nodes whose code is done before that of node `i` starts, where that
  runs in parallel: of `f.thenAccept(λ)` those that `f` stands for.
  """
  @spec follows(t(), non_neg_integer()) :: MapSet.t(non_neg_integer())
  def follows(parallel, i) do
    (parallel.follows[i] || [])
    |> closed(parallel.follows, %{}, i)
    |> Map.keys()
    |> MapSet.new()
  end

  @doc """
  Whether `code`, which intercepts a call, lets it run beside the caller: a
  framework with the concern `async`.
  """
  @spec async?(Element.t() | nil) :: boolean()
  def async?(%Element{type: "component", key: "aspect " <> _} = code),
    do: "async" in List.wrap(get_in(code.attributes, ["aspect", "concerns"]))

  def async?(_code), do: false

  defp marked?(node), do: is_map_key(node, "parallel") or is_map_key(node, "waits_for")

  # `ends` with the node `at` for all of `on`, and for what they follow.
  # What has an end is not visited again.
  defp closed([], _follows, ends, _at), do: ends

  defp closed([i | on], follows, ends, at) when is_map_key(ends, i),
    do: closed(on, follows, ends, at)

  defp closed([i | on], follows, ends, at),
    do: closed(Map.get(follows, i, []) ++ on, follows, Map.put(ends, i, at), at)
end
