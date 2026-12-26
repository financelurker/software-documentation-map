# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapReach.Order do
  @moduledoc """
  Where a step of a method stands in its code, read from the method's
  `control_flow` attribute, as the specification's "The order within a
  method" says, for every reader that lists what a method does: the
  core's query and the diagrams.

  Everything here is a pure function of the graph and the steps.
  """

  @doc """
  The nodes of `control_flow` that call the method with key `key`,
  in the order of the code. The body of a lambda (a node with
  `lambda: true`) counts where the lambda is used, not where it is
  written: at the node it names as `runs`, or else at the first node that
  is called on it or is given it as an argument, if there is one. A node that hands the method to code outside
  the map (as one of its `handed`) counts as a call of it.
  """
  @spec calls_to(map() | nil, String.t()) :: [non_neg_integer()]
  def calls_to(%{"nodes" => nodes}, key) when is_list(nodes) do
    calls =
      for {%{"kind" => "call", "method" => ^key} = node, i} <- Enum.with_index(nodes),
          do: {node, i}

    used = used(nodes, calls)
    handed = for {at, ^key, _line} <- handed(nodes), do: at
    calls |> Enum.map(fn {node, i} -> at(node, i, used) end) |> Kernel.++(handed) |> Enum.sort()
  end

  def calls_to(_flow, _key), do: []

  @doc """
  Where in the code what node `i` of `control_flow` stands for runs: at
  the node itself, or for the body of a lambda where it is used, as
  `calls_to/2` counts.
  """
  @spec place(map(), non_neg_integer()) :: non_neg_integer()
  def place(%{"nodes" => nodes}, i) do
    node = Enum.at(nodes, i)
    at(node, i, used(nodes, [{node, i}]))
  end

  @doc """
  The place (`place/2`) where a method goes on to what it intercepts: that
  of the first of its steps `proceed`, or `nil` if it has none.
  """
  @spec proceeds(map()) :: non_neg_integer() | nil
  def proceeds(%{"steps" => steps, "control_flow" => flow}) do
    case for(%{"kind" => "proceed", "nodes" => [i | _]} <- steps, do: i) do
      [] -> nil
      nodes -> place(flow, Enum.min(nodes))
    end
  end

  def proceeds(_attributes), do: nil

  @doc """
  The keys of the methods that `control_flow` calls behind the last place
  (`place/2`) where a method goes on to what it intercepts, each once, in
  the order of the code. Empty for a method that does not go on.
  """
  @spec behind(map()) :: [String.t()]
  def behind(%{"steps" => steps, "control_flow" => %{"nodes" => nodes} = flow}) do
    case for(%{"kind" => "proceed", "nodes" => on} <- steps, i <- on, do: i) do
      [] ->
        []

      on ->
        last = place(flow, Enum.max(on))
        calls = for {%{"kind" => "call"} = node, i} <- Enum.with_index(nodes), do: {node, i}
        used = used(nodes, calls)

        for({node, i} <- calls, do: {at(node, i, used), node["method"]})
        |> Enum.filter(fn {at, method} -> at > last and method != nil end)
        |> Enum.sort()
        |> Enum.uniq_by(&elem(&1, 1))
        |> Enum.map(&elem(&1, 1))
    end
  end

  def behind(_attributes), do: []

  # The node at which the result of each node is first used: the first
  # call made on it or given it as an argument. Read only for a lambda
  # among `calls`, so empty without one.
  defp used(nodes, calls) do
    if Enum.any?(calls, &match?({%{"lambda" => true}, _i}, &1)) do
      for {node, j} <- Enum.with_index(nodes),
          value <- [node["on"] | List.wrap(node["from"])],
          %{"node" => i} <- one_of(value),
          reduce: %{} do
        used -> Map.put_new(used, i, j)
      end
    else
      %{}
    end
  end

  # The methods that nodes hand to code outside the map, as calls.
  defp handed(nodes) do
    for {%{"handed" => keys} = node, i} <- Enum.with_index(nodes),
        key <- keys,
        do: {i, key, node["line"]}
  end

  defp one_of(%{"one_of" => values}) when is_list(values), do: values
  defp one_of(value), do: [value]

  defp at(%{"lambda" => true, "runs" => at}, _i, _used), do: at
  defp at(%{"lambda" => true}, i, used), do: Map.get(used, i, i)
  defp at(_node, i, _used), do: i

  @doc """
  The steps out of a method in the order of its code, so that every
  reader lists them alike. A step is a tuple that starts with its link;
  `key` gives the key of an element by its id.

    * A call stands at the first node that makes it (as `calls_to/2`
      counts them). A call that no node makes stands at its `lines`, as
      a view gives them to a call made through a function it hides, or
      else stays behind the call before it.
    * `{:node, i}` in the place of a link stands behind what runs at the
      node `i`.
    * Any other link stands at its `lines`; one without stands at the
      end, such as a message sent with the value the method returns.
    * A step at its `lines` stands at the first place they give. On a
      line, that is the first call node that is no step of its own: the
      call that does it, not one in its arguments. A call is not placed
      before the call before it where the line has a later such node. If
      each node of the line is a step of its own, it is the first. A node
      that a `{:node, i}` names does nothing else and is no place.
    * Code that the compiler repeats on several ways out, such as the
      body of a `finally`, stands at its last copy, where the source has
      it: the last node on the same line that calls the same method.

  Steps at the same place keep their order, and so do all steps of a
  method whose `control_flow` has no nodes.
  """
  @spec in_order([step], map() | nil, (String.t() -> String.t() | nil)) :: [step]
        when step: tuple()
  def in_order([_, _ | _] = steps, %{"nodes" => nodes}, key) when is_list(nodes) do
    calls = for {%{"kind" => "call"} = node, i} <- Enum.with_index(nodes), do: {node, i}
    used = used(nodes, calls)

    calls =
      calls
      |> Enum.map(fn {node, i} -> {at(node, i, used), node["method"], node["line"]} end)
      |> Enum.sort_by(&elem(&1, 0))

    # What a node hands over runs behind what the node does itself.
    handed = for {at, method, line} <- handed(nodes), do: {at + 0.5, method, line}

    by_method =
      Enum.reduce(calls ++ handed, %{}, fn {at, method, line}, places ->
        placed(places, method, line, at)
      end)

    links = Enum.map(steps, &elem(&1, 0))

    by_line =
      if Enum.any?(links, &match?(%{attributes: %{"lines" => [_ | _]}}, &1)),
        do:
          calls |> Enum.reject(fn {at, _, _} -> {:node, at} in links end) |> on_lines(links, key),
        else: %{}

    steps
    |> Enum.map_reduce(-1, fn
      {{:node, i}} = step, last ->
        {{i + 0.75, step}, last}

      step, last ->
        case {elem(step, 0), place(elem(step, 0), by_method, by_line, key, last)} do
          {%{type: "calls"}, nil} -> {{last, step}, last}
          {%{type: "calls"}, at} -> {{at, step}, at}
          {_link, at} -> {{at || :end, step}, last}
        end
    end)
    |> elem(0)
    |> Enum.sort_by(&elem(&1, 0))
    |> Enum.map(&elem(&1, 1))
  end

  def in_order(steps, _flow, _key), do: steps

  # The first node of `key` with what marks its copies, moved to a later
  # copy.
  defp placed(places, nil, _mark, _at), do: places

  defp placed(places, key, mark, at) do
    case places do
      %{^key => {^mark, _first}} when mark != nil -> %{places | key => {mark, at}}
      %{^key => _} -> places
      _ -> Map.put(places, key, {mark, at})
    end
  end

  # The call nodes of each line in the order of the code, each with
  # whether it is a step of its own (the node of a call among `links`); a
  # call that a line repeats counts at its last copy.
  defp on_lines(calls, links, key) do
    own = for %{type: "calls", to: to} <- links, into: MapSet.new(), do: key.(to)
    copies = for {at, method, line} <- calls, into: %{}, do: {{line, method}, at}

    calls
    |> Enum.map(fn {_at, method, line} -> {line, method} end)
    |> Enum.uniq()
    |> Enum.group_by(&elem(&1, 0), fn {_line, method} = copy ->
      {copies[copy], MapSet.member?(own, method)}
    end)
  end

  defp place(%{type: "calls", to: to} = link, by_method, by_line, key, last),
    do: node_of(by_method[key.(to)]) || at_lines(link, by_line, last)

  defp place(link, _by_method, by_line, _key, _last), do: at_lines(link, by_line, -1)

  defp at_lines(%{attributes: %{"lines" => lines}}, by_line, from) when is_list(lines) do
    lines
    |> Enum.flat_map(&List.wrap(on_line(Map.get(by_line, &1, []), from)))
    |> Enum.min(fn -> nil end)
  end

  defp at_lines(_link, _by_line, _from), do: nil

  # Where a step stands on a line: at the first call node that is no step
  # of its own, not before `from` if the line has such a node later, or
  # else at its first call node.
  defp on_line([], _from), do: nil

  defp on_line([{first, _own?} | _] = nodes, from) do
    free = for {at, false} <- nodes, do: at
    Enum.find(free, &(&1 >= from)) || List.first(free) || first
  end

  defp node_of({_mark, at}), do: at
  defp node_of(nil), do: nil
end
