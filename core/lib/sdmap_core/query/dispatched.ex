# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCore.Query.Dispatched do
  @moduledoc """
  The methods that the dispatched calls of a map may reach, for the
  queries: `mark/2` puts on each `calls` link with `dispatch: true` what
  `SdmapReach.Dispatch.reached/2` has for it, the ids of the methods that
  the places in the caller's code reach together, as outputs that draw
  the code show them. A link that it has nothing for stays as it is, and
  a query then follows every method that overrides or implements the
  called one, as the specification says.

  The mark is no attribute of the map: it travels on the links from the
  whole map through the projection of a view (which must keep it and join
  it where it makes one link of several, see `merged/3`) into the index,
  where `split/1` takes it off the links again.

  A second mark travels with it as far as the links stay apart: the ids
  of the methods that such a call reaches for sure
  (`SdmapReach.Dispatch.certain/2`), which `certain/1` reads.

  A third one, on any `calls` link, is the object that the call is made
  on (`SdmapReach.Passing.find/1`), which `objects/1` reads: it decides
  whether the call passes a proxy.
  """

  alias SdmapReach.CallTargets
  alias SdmapSdk.Link

  @mark "sdmap.reaches"
  @certain "sdmap.certain"
  @object "sdmap.object"
  @marks [@mark, @certain, @object]

  @doc """
  The links of the whole map, the `calls` links marked with the object they
  are made on, and the dispatched ones with the ids of the methods they
  may reach, which `targets` has. Links that are marked already stay.
  """
  @spec mark([Link.t()], CallTargets.t()) :: [Link.t()]
  def mark(links, targets) do
    reached = CallTargets.reached(targets)
    certain = CallTargets.certain(targets)
    passing = CallTargets.passing(targets)

    Enum.map(links, fn
      %Link{type: "calls", attributes: a} = l when not is_map_key(a, @mark) ->
        at = {l.from, l.to}
        a = marked(a, @object, passing[at])
        dispatched? = a["dispatch"] == true
        a = if dispatched?, do: marked(a, @mark, reached[at]), else: a
        %{l | attributes: if(dispatched?, do: marked(a, @certain, certain[at]), else: a)}

      l ->
        l
    end)
  end

  defp marked(attributes, _mark, nil), do: attributes
  defp marked(attributes, mark, ids), do: Map.put(attributes, mark, ids)

  @doc "What the dispatched calls of marked links reach for sure, by the `from` and `to` of the link."
  @spec certain([Link.t()]) :: %{{String.t(), String.t()} => [String.t()]}
  def certain(links) do
    for %Link{attributes: %{@certain => ids}} = l <- links, into: %{}, do: {{l.from, l.to}, ids}
  end

  @doc "The objects that the calls of marked links are made on, by the `from` and `to` of the link."
  @spec objects([Link.t()]) :: SdmapReach.Passing.t()
  def objects(links) do
    for %Link{attributes: %{@object => object}} = l <- links,
        into: %{},
        do: {{l.from, l.to}, object}
  end

  @doc """
  The links without their marks, and the marks: the ids of the methods a
  dispatched call may reach, by the `from` and `to` of its link.
  """
  @spec split([Link.t()]) :: {[Link.t()], %{{String.t(), String.t()} => [String.t()]}}
  def split(links) do
    Enum.map_reduce(links, %{}, fn
      %Link{attributes: %{@mark => ids} = a} = l, acc ->
        {%{l | attributes: Map.drop(a, @marks)}, Map.put(acc, {l.from, l.to}, ids)}

      %Link{attributes: a} = l, acc when is_map_key(a, @certain) or is_map_key(a, @object) ->
        {%{l | attributes: Map.drop(a, @marks)}, acc}

      l, acc ->
        {l, acc}
    end)
  end

  @doc """
  The `attributes` of a link that stands for the calls `links` of the
  method `to`, with the mark of them all: what the dispatched ones reach
  together, and the method itself for a call that is not dispatched. No
  mark if one of the dispatched calls has none, or if the link itself is
  not dispatched; never the mark of what a call reaches for sure. The
  object is that of the calls if all have the same.
  """
  @spec merged(map(), [Link.t()], String.t()) :: map()
  def merged(attributes, links, to) do
    attributes = attributes |> Map.drop([@certain, @object]) |> reaching(links, to)

    case links |> Enum.map(& &1.attributes[@object]) |> Enum.uniq() do
      [object] -> marked(attributes, @object, object)
      _several -> attributes
    end
  end

  defp reaching(%{"dispatch" => true} = attributes, links, to) do
    ids =
      Enum.reduce_while(links, [], fn
        %Link{attributes: %{"dispatch" => true, @mark => ids}}, acc -> {:cont, ids ++ acc}
        %Link{attributes: %{"dispatch" => true}}, _acc -> {:halt, nil}
        _direct, acc -> {:cont, [to | acc]}
      end)

    if ids != nil and Enum.any?(links, &is_map_key(&1.attributes, @mark)),
      do: Map.put(attributes, @mark, ids |> Enum.uniq() |> Enum.sort()),
      else: Map.delete(attributes, @mark)
  end

  defp reaching(attributes, _links, _to), do: Map.delete(attributes, @mark)
end
