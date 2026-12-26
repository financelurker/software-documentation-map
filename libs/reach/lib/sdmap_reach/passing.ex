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

  The class of that object decides too where the code runs only for the
  objects of some of the classes that inherit the method
  (`scope.objects` of the link).

  `find/2` reads both from the control flow of the callers, once for the
  whole map. `through/4` applies what it found.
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
  Whether links with `scope.objects` hold for the objects that a call may
  run a method on: `:yes` for all of them, `:no` for none, by the ids of
  the method and of the code that intercepts it. A link that is not there
  may hold.
  """
  @type held :: %{{String.t(), String.t()} => :yes | :no}

  @typedoc """
  What is known of a call: the object, nil where the classes of the two
  methods decide, with the links that hold if there are any to tell, or
  the keys of the classes that the object is of (`on/2`, `entered/1`).
  """
  @type at :: object() | nil | {object() | nil, held() | [String.t()]}

  @typedoc """
  What is known by the ids of the calling and the called method (`from`
  and `to` of the `calls` link), where it says something else than the
  classes of the two methods do.
  """
  @type t :: %{{String.t(), String.t()} => at()}

  @doc """
  What is known of the calls of a map with these links. A call is left out
  where the control flow of the caller is missing or truncated: then the
  classes decide.
  """
  @spec find(Dispatch.t(), [Link.t()]) :: t()
  def find(index, links) do
    index |> objects() |> Map.merge(held(index, links), fn _call, o, {nil, held} -> {o, held} end)
  end

  defp objects(index) do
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

  # ---- Classes of the object ----

  # Places that may run the same methods for the same classes (the groups of
  # `SdmapReach.Dispatch`) share the answer.
  defp held(index, links) do
    asked =
      for %Link{type: "intercepts", attributes: %{"scope" => %{"objects" => objects}}} = l <-
            links,
          do: {l.to, {l.from, MapSet.new(objects)}}

    asked = Enum.group_by(asked, &elem(&1, 0), &elem(&1, 1))
    callers = if asked == %{}, do: [], else: index.functions

    {found, _seen} =
      Enum.flat_map_reduce(callers, %{}, fn {_key, caller}, seen ->
        caller |> groups(index) |> Enum.flat_map_reduce(seen, &held(index, asked, caller, &1, &2))
      end)

    Map.new(found)
  end

  defp held(index, asked, caller, {to, groups}, seen) do
    groups = groups |> Enum.uniq() |> Enum.sort()
    seen = Map.put_new_lazy(seen, groups, fn -> for_groups(index, asked, groups) end)
    {if(seen[groups] == %{}, do: [], else: [{{caller.id, to}, {nil, seen[groups]}}]), seen}
  end

  # The groups of the places where the caller calls each method, nil for
  # one that is not dispatched.
  defp groups(caller, index) do
    for %{"kind" => "call", "method" => key} = node <- flow(caller),
        %Element{id: id} <- [index.functions[key]] do
      {id, index.places[{caller.id, id, node}]}
    end
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
  end

  defp for_groups(index, asked, groups) do
    targets = if nil in groups or 0 in groups, do: [], else: Enum.map(groups, &index.groups[&1])

    for {id, classes} <-
          targets
          |> Enum.concat()
          |> Enum.filter(&is_map_key(asked, elem(&1, 1)))
          |> Enum.group_by(&elem(&1, 1), &elem(&1, 0)),
        {from, objects} <- asked[id],
        holds = holds(classes, objects),
        holds != :maybe,
        into: %{},
        do: {{id, from}, holds}
  end

  defp holds(classes, objects) do
    case classes |> Enum.map(&MapSet.member?(objects, &1)) |> Enum.uniq() do
      [true] -> :yes
      [false] -> :no
      _ -> :maybe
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
  What is known of the call of one method in another, by the id of the
  calling method and that of the method that runs, which may be one of the
  `implementations` of the method that the code names (see
  `SdmapReach.Dispatch.implementations/2`): nil where the classes decide.
  """
  @spec lookup(t(), %{String.t() => [Element.t()]}) :: (String.t(), String.t() -> at())
  def lookup(passing, implementations) do
    above =
      for to <- passing |> Map.keys() |> Enum.map(&elem(&1, 1)) |> Enum.uniq(),
          %Element{id: id} <- Map.get(implementations, to, []),
          id != to,
          reduce: %{} do
        above -> Map.update(above, id, [to], &[to | &1])
      end

    fn from, to ->
      for(id <- [to | Map.get(above, to, [])], at = passing[{from, id}], do: at) |> together()
    end
  end

  # What is known of the calls of several methods that run the same one.
  defp together([]), do: nil
  defp together([at]), do: at

  defp together(several) do
    {objects, held} = several |> Enum.map(&parts/1) |> Enum.unzip()

    held =
      Enum.reduce(held, fn one, other ->
        Map.filter(one, fn {link, holds} -> other[link] == holds end)
      end)

    {objects |> Enum.reject(&is_nil/1) |> joined(), held}
  end

  defp parts({object, held}), do: {object, held}
  defp parts(object), do: {object, %{}}

  @doc """
  What is known where a contract enters a method, from the attribute
  `beans` of its link: the keys of the classes of the objects, or nil.
  """
  @spec entered([String.t()] | nil) :: at()
  def entered(beans), do: on(:outside, beans || [])

  @doc """
  What is known of a call, for the part of it that is made on objects of
  these classes, such as a branch of a dispatched call.
  """
  @spec on(at(), [String.t()]) :: at()
  def on({object, _held}, classes), do: {object, classes}
  def on(object, classes), do: {object, classes}

  @doc """
  The `intercepts` links among `links` whose code runs where a method of
  the class `caller_class` calls one of the class `callee_class`, with
  what `lookup/2` knows of the call. Those that may or may not run there
  are `heuristic`.
  """
  @spec through([Link.t()], at(), String.t() | nil, String.t() | nil) :: [Link.t()]
  def through(links, at, caller_class, callee_class) do
    Enum.flat_map(links, fn link ->
      case passes(link, at, caller_class, callee_class) do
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
  @spec passes(Link.t(), at(), String.t() | nil, String.t() | nil) :: :yes | :maybe | :no
  def passes(link, at, caller_class, callee_class) do
    case by_proxy(link, at, caller_class, callee_class) do
      :no -> :no
      :yes -> on_object(link, at)
      :maybe -> if on_object(link, at) == :no, do: :no, else: :maybe
    end
  end

  defp by_proxy(link, {object, _held}, caller_class, callee_class),
    do: by_proxy(link, object, caller_class, callee_class)

  defp by_proxy(%Link{attributes: a} = link, object, caller_class, callee_class) do
    by_class? = Index.passes?(link, caller_class, callee_class)

    case if(a["mechanism"] == "proxy", do: object, else: :outside) do
      nil -> if by_class?, do: :yes, else: :no
      :inside -> :no
      :outside -> :yes
      :mixed -> :maybe
      :unclear -> if by_class?, do: :yes, else: :maybe
    end
  end

  defp on_object(%Link{attributes: %{"scope" => %{"objects" => objects}}} = link, at) do
    case at do
      {_object, classes} when is_list(classes) -> holds(classes, MapSet.new(objects))
      {_object, held} -> Map.get(held, {link.to, link.from}, :maybe)
      _object -> :maybe
    end
  end

  defp on_object(_link, _at), do: :yes
end
