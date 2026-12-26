# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapReach.Passing do
  @moduledoc """
  Whether a call passes the code that a proxy puts round the called
  method (`mechanism: proxy`), for every reader of a map (rule 7 of the
  specification's "Following a chain").

  A framework hands out the proxy in place of its object. So the object
  that a call is made on decides, not the class of the caller: a call on
  `this`, on an object that was handed `this` (such as from an inner
  class to its outer object), or on one that the code makes itself with
  `new`, does not pass the proxy; one on an object that was injected
  does, even in the same class.

  `find/1` reads the objects from the control flow of the callers, once
  for the whole map. `through/4` applies what it found.
  """

  alias SdmapReach.Dispatch
  alias SdmapSdk.Aspect.Index
  alias SdmapSdk.{Element, Link}

  @typedoc """
  On which object the places of a call are made: all on one without a
  proxy (`:inside`), all on one that was injected (`:outside`), some on
  each (`:mixed`), or some on one that the code does not place
  (`:unclear`).
  """
  @type object :: :inside | :outside | :mixed | :unclear

  @typedoc """
  The objects by the ids of the calling and the called method (`from` and
  `to` of the `calls` link), where they say something else than the
  classes of the two methods do.
  """
  @type t :: %{{String.t(), String.t()} => object()}

  @doc """
  The objects of the calls of a map. A call is left out where the control
  flow of the caller is missing or truncated: then the classes decide.
  """
  @spec find(Dispatch.t()) :: t()
  def find(index) do
    {found, _state} =
      index.functions
      |> Enum.sort_by(&elem(&1, 0))
      |> Enum.flat_map_reduce(%{seen: %{}, classes: %{}}, fn {_key, caller}, state ->
        calls(index, caller, state)
      end)

    Map.new(found)
  end

  defp calls(index, caller, state) do
    nodes =
      for %{"kind" => "call", "method" => key} = node <- flow(caller),
          %Element{} = target <- [index.functions[key]],
          is_map_key(node, "on") or (is_map_key(node, "lambda") and not Dispatch.lambda?(target)),
          do: {target, node}

    {placed, state} =
      Enum.map_reduce(nodes, state, fn {target, node}, state ->
        {m, value} = Dispatch.object(index, node, caller)
        {object, seen} = place(index, m, value, state.seen)
        {{target, object}, %{state | seen: seen}}
      end)

    placed
    |> Enum.group_by(&elem(&1, 0).id)
    |> Enum.sort()
    |> Enum.flat_map_reduce(state, fn {id, [{target, _} | _] = places}, state ->
      {classes, state} = classes(index, target, state)
      object = places |> Enum.map(&elem(&1, 1)) |> joined()

      if tells?(object, caller.parent, classes),
        do: {[{{caller.id, id}, object}], state},
        else: {[], state}
    end)
  end

  defp flow(%Element{attributes: %{"control_flow" => %{"nodes" => nodes} = flow}}),
    do: if(flow["truncated"] == true, do: [], else: nodes)

  defp flow(_method), do: []

  # The classes whose method the call may run.
  defp classes(index, %Element{id: id} = target, state) do
    case state.classes do
      %{^id => classes} ->
        {classes, state}

      known ->
        methods = [target | Map.get(index.implementations, target.id, [])]
        classes = MapSet.new(methods, & &1.parent)
        {classes, %{state | classes: Map.put(known, id, classes)}}
    end
  end

  # Whether the object says something else than the classes do.
  defp tells?(:mixed, _class, _classes), do: true
  defp tells?(:inside, class, classes), do: classes != MapSet.new([class])
  defp tells?(_object, class, classes), do: MapSet.member?(classes, class)

  defp joined(objects) do
    case Enum.uniq(objects) do
      [] -> nil
      [object] -> object
      several -> if :inside in several, do: :mixed, else: :unclear
    end
  end

  # ---- Values ----

  # Where a value in the flow of method `m` comes from. What a field, a
  # parameter or a node holds is looked at once (`seen`); while it is, it
  # is unclear to itself.
  defp place(_index, _m, %{"this" => true}, seen), do: {:inside, seen}

  defp place(index, m, %{"one_of" => values}, seen) when is_list(values),
    do: all(index, for(v <- values, do: {m, v}), seen)

  defp place(index, m, %{"node" => i}, seen) when is_integer(i),
    do:
      once(seen, {:node, m.key, i}, fn seen ->
        {node, seen} = at(seen, m, i)
        node(index, m, node, seen)
      end)

  defp place(index, m, %{"parameter" => i}, seen) when is_integer(i) do
    once(seen, {:parameter, m.key, i}, fn seen ->
      {values, seen} =
        Enum.map_reduce(index.passed[m.key] || [], seen, fn {key, n}, seen ->
          caller = index.functions[key]
          {node, seen} = at(seen, caller, n)
          {{caller, node && Enum.at(node["from"] || [], i)}, seen}
        end)

      all(index, values, seen)
    end)
  end

  defp place(index, m, %{"field" => name, "of" => %{"this" => true}}, seen) do
    class = Dispatch.owner_key(index, m)
    once(seen, {:field, class, name}, &field(index, class, name, &1))
  end

  defp place(_index, _m, _value, seen), do: {:unclear, seen}

  # The node `i` of the flow of `m`, nil where the flow is not whole.
  defp at(seen, m, i) do
    seen = Map.put_new_lazy(seen, {:flow, m.key}, fn -> m |> flow() |> List.to_tuple() end)
    nodes = seen[{:flow, m.key}]
    {if(i < tuple_size(nodes), do: elem(nodes, i)), seen}
  end

  defp once(seen, at, fun) do
    case seen do
      %{^at => object} ->
        {object, seen}

      _ ->
        {object, seen} = fun.(Map.put(seen, at, :unclear))
        {object, Map.put(seen, at, object)}
    end
  end

  defp all(_index, [], seen), do: {:unclear, seen}

  defp all(index, values, seen) do
    {objects, seen} = Enum.map_reduce(values, seen, fn {m, v}, s -> place(index, m, v, s) end)
    {joined(objects), seen}
  end

  # What is injected into a field, else what the code writes to it, if all
  # of that is in sight.
  defp field(index, class, name, seen) do
    with :none <- Dispatch.point(index, class, {"field", name}),
         %{"in" => owner} <- Dispatch.written_in_sight(index, class, name) do
      values =
        for {key, value} <- index.written[{owner, name}] || [], do: {index.functions[key], value}

      all(index, values, seen)
    else
      nil -> {:unclear, seen}
      _beans -> {:outside, seen}
    end
  end

  defp node(_index, _m, %{"kind" => "create"}, seen), do: {:inside, seen}

  # A reference to a method (`this::check`) runs on the object it has.
  defp node(index, m, %{"kind" => "call", "lambda" => true} = reference, seen),
    do: place(index, m, reference["on"], seen)

  # A method that Spring and others override to hand out an object, or one
  # outside the map, such as `provider.getObject()`: what it is called on
  # was injected.
  defp node(index, m, %{"kind" => "call", "method" => key} = call, seen) do
    injected? =
      call["this"] == true and
        Dispatch.point(index, Dispatch.owner_key(index, m), {"method", key}) != :none

    cond do
      injected? ->
        {:outside, seen}

      is_map_key(index.functions, key) or not is_map_key(call, "on") ->
        {:unclear, seen}

      true ->
        {object, seen} = place(index, m, call["on"], seen)
        {if(object == :outside, do: :outside, else: :unclear), seen}
    end
  end

  defp node(_index, _m, _node, seen), do: {:unclear, seen}

  # ---- Reading ----

  @doc """
  The object that one method calls another on, by the id of the calling
  method and that of the method that runs, which may be one of the
  `implementations` of the method that the code names (see
  `SdmapReach.Dispatch.implementations/2`): nil where the classes decide.
  """
  @spec lookup(t(), %{String.t() => [Element.t()]}) :: (String.t(), String.t() -> object() | nil)
  def lookup(passing, implementations) do
    above =
      for to <- passing |> Map.keys() |> Enum.map(&elem(&1, 1)) |> Enum.uniq(),
          %Element{id: id} <- Map.get(implementations, to, []),
          id != to,
          reduce: %{} do
        above -> Map.update(above, id, [to], &[to | &1])
      end

    fn from, to ->
      for(id <- [to | Map.get(above, to, [])], object = passing[{from, id}], do: object)
      |> joined()
    end
  end

  @doc """
  The `intercepts` links among `links` whose code runs where a method of
  the class `caller_class` calls one of the class `callee_class`, on the
  `object` that `lookup/2` gives. Those of a proxy that the call may or
  may not pass are `heuristic`.
  """
  @spec through([Link.t()], object() | nil, String.t() | nil, String.t() | nil) :: [Link.t()]
  def through(links, object, caller_class, callee_class) do
    Enum.flat_map(links, fn link ->
      case passes(link, object, caller_class, callee_class) do
        :yes -> [link]
        :maybe -> [%{link | attributes: Map.put(link.attributes, "heuristic", true)}]
        :no -> []
      end
    end)
  end

  @doc """
  Whether a call passes an `intercepts` link (see `through/4`). Without an
  object the classes decide, as `SdmapSdk.Aspect.Index.passes?/3` says.
  """
  @spec passes(Link.t(), object() | nil, String.t() | nil, String.t() | nil) ::
          :yes | :maybe | :no
  def passes(%Link{attributes: a} = link, object, caller_class, callee_class) do
    by_class? = Index.passes?(link, caller_class, callee_class)

    case if(a["mechanism"] == "proxy", do: object, else: :outside) do
      nil -> if by_class?, do: :yes, else: :no
      :inside -> :no
      :outside -> :yes
      :mixed -> :maybe
      :unclear -> if by_class?, do: :yes, else: :maybe
    end
  end
end
