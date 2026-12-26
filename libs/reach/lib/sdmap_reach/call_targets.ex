# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapReach.CallTargets do
  @moduledoc """
  What the dispatched calls of a map run, found once for every reader:
  the core finds it when it has built a map, keeps it with the map and
  hands it to its queries and to the outputs (`call_targets` of
  `SdmapSdk.Output.Input`).

  It holds no elements but their keys and ids, and what several calls
  share only once. So it is small next to the map, and stays so when it is
  written to a file or copied to another process. `index/2` gives it
  the elements back.
  """

  alias SdmapReach.{Dispatch, Passing}
  alias SdmapSdk.{Element, Link}

  @enforce_keys [:index, :calls, :methods, :certain, :variants, :passing]
  defstruct @enforce_keys

  # `calls` has the number of what each call reaches in `methods`.
  @opaque t :: %__MODULE__{
            index: map(),
            calls: %{{String.t(), String.t()} => non_neg_integer()},
            methods: %{non_neg_integer() => [String.t()]},
            certain: %{{String.t(), String.t()} => [String.t()]},
            variants: %{String.t() => [String.t()]},
            passing: Passing.t()
          }

  @doc "What the dispatched calls of the whole map with these elements and links run."
  @spec find([Element.t()], [Link.t()]) :: t()
  def find(elements, links) do
    index = Dispatch.index(elements, links, Dispatch.implementations(elements, links))
    reached = Dispatch.reached(index, elements)
    methods = reached |> Map.values() |> Enum.uniq() |> Enum.sort() |> Enum.with_index()
    numbers = Map.new(methods)

    %__MODULE__{
      index: Dispatch.pack(index),
      calls: Map.new(reached, fn {call, ids} -> {call, numbers[ids]} end),
      methods: Map.new(methods, fn {ids, n} -> {n, ids} end),
      certain: Dispatch.certain(index, links),
      variants:
        Map.new(Dispatch.variants(index), fn {id, classes} -> {id, Enum.map(classes, & &1.id)} end),
      passing: Passing.find(index, links)
    }
  end

  @doc """
  The index for `SdmapReach.Dispatch.targets/5`, with the elements of the
  map, or with those that a view shows in their place under the same ids.
  """
  @spec index(t(), [Element.t()]) :: Dispatch.t()
  def index(%__MODULE__{index: index}, elements), do: Dispatch.unpack(index, elements)

  @doc "The methods that implement each method, as `SdmapReach.Dispatch.implementations/2` has them."
  @spec implementations(t(), %{String.t() => Element.t()}) :: %{String.t() => [Element.t()]}
  def implementations(%__MODULE__{index: index}, by_id),
    do: Dispatch.implementations_in(index, by_id)

  @doc "The methods that each dispatched call reaches, as `SdmapReach.Dispatch.reached/2` has them."
  @spec reached(t()) :: %{{String.t(), String.t()} => [String.t()]}
  def reached(%__MODULE__{calls: calls, methods: methods}),
    do: Map.new(calls, fn {call, n} -> {call, methods[n]} end)

  @doc """
  The methods that each dispatched call reaches (see `reached/1`), sorted
  by key and id, where the called method is one that others override or
  implement. Calls that reach the same methods share the list.
  """
  @spec methods(t(), %{String.t() => Element.t()}) :: %{{String.t(), String.t()} => [Element.t()]}
  def methods(%__MODULE__{} = targets, by_id) do
    methods =
      Map.new(targets.methods, fn {n, ids} ->
        {n, ids |> Enum.map(&by_id[&1]) |> Enum.sort_by(&{&1.key, &1.id})}
      end)

    for {{_from, to} = call, n} <- targets.calls,
        is_map_key(targets.index.implementations, to),
        into: %{},
        do: {call, methods[n]}
  end

  @doc "The methods that a call reaches for sure, as `SdmapReach.Dispatch.certain/2` has them."
  @spec certain(t()) :: %{{String.t(), String.t()} => [String.t()]}
  def certain(%__MODULE__{certain: certain}), do: certain

  @doc """
  The classes for whose objects a method runs something else, as
  `SdmapReach.Dispatch.variants/1` has them, from the elements by id.
  """
  @spec variants(t(), %{String.t() => Element.t()}) :: %{String.t() => [Element.t()]}
  def variants(%__MODULE__{variants: variants}, by_id),
    do: Map.new(variants, fn {id, classes} -> {id, Enum.map(classes, &by_id[&1])} end)

  @doc "What is known of the call of one method in another, as `SdmapReach.Passing.lookup/2` gives it."
  @spec object(t(), %{String.t() => Element.t()}) ::
          (String.t(), String.t() -> Passing.at())
  def object(%__MODULE__{passing: passing} = targets, by_id),
    do: Passing.lookup(passing, implementations(targets, by_id))

  @doc "On which objects calls are made, as `SdmapReach.Passing.find/2` has them."
  @spec passing(t()) :: Passing.t()
  def passing(%__MODULE__{passing: passing}), do: passing
end
