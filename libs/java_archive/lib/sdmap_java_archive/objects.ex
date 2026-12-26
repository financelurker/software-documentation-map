# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaArchive.Objects do
  @moduledoc """
  The objects in the collections and other containers of the JDK that the
  code of a source fills itself: the attribute `objects` of the
  specification, on calls and on fields.

  For `for (Port port : List.of(new PortA(), new PortB()))`, the calls of
  `List.of`, `List.iterator()` and `Iterator.next()` name the two objects.
  The same holds for `new ArrayList<>()` with its `add`, maps (their
  values), streams, `Optional`, `AtomicReference`, `CompletableFuture`, what
  a function makes (`PortA::new`), and what `Objects.requireNonNull` hands
  on, in a variable or in a private or final field.

  A container counts as long as the code in sight has it to itself: once it
  is returned, stored elsewhere or passed to other code, or gets
  something that is not known, nothing is said about it. An object from
  another method is named by its class.

  A lambda or method reference that a method of the JDK gets has as
  `receives` what that method gives it (see `SdmapJavaArchive.Given`).
  """

  alias SdmapJavaArchive.Given

  @max_rounds 4
  # Values are followed that far.
  @max_steps 20

  @containers ~r/^java\.util\.(concurrent\.)?(\w*(List|Set|Map|Queue|Deque|Stack|Vector|Hashtable)|atomic\.AtomicReference|CompletableFuture)$/
  @made ~r/^java\.util\.((List|Set|stream\.Stream|Optional)#of(Nullable)?|Arrays#asList|Collections#singleton(List)?|concurrent\.CompletableFuture#completedFuture)\(/
  @made_map ~r/^java\.util\.(Map#(of|entry)|Collections#singletonMap)\(/
  @passed ~r/^java\.util\.((List|Set|Map)#copyOf|Collections#(unmodifiable|synchronized)\w+)\(/
  @taken ~w(element entrySet filter findAny findFirst get getFirst getLast getValue iterator join
            limit listIterator max min next orElseThrow parallelStream peek peekFirst peekLast poll
            pollFirst pollLast pop previous remove removeFirst removeLast skip sorted distinct stream
            toList values computeIfAbsent)
  @taken_or ~w(orElse getOrDefault)
  @mapped ~w(map thenApply)
  @checked ~r/^java\.util\.Objects#requireNonNull(Else)?\(/
  @called ~r/^java\.util\.(function\.Supplier#get|concurrent\.(Callable#call|CompletableFuture#supplyAsync))\(/

  # What puts its last argument, or what that holds, into a container.
  @adds ~w(add complete addFirst addLast offer offerFirst offerLast push put putIfAbsent set lazySet getAndSet)
  @adds_all ~w(addAll putAll)
  # What changes it in another way, or gives a view that does.
  @changes ~w(subList subMap headMap tailMap descendingMap descendingSet merge compute computeIfPresent replaceAll replace compareAndSet updateAndGet
              getAndUpdate accumulateAndGet getAndAccumulate setValue completeAsync
              completeOnTimeout orTimeout toCompletableFuture)
  # What code of the JDK only reads.
  @reads ~r/^java\.(lang\.String\w*#|io\.|util\.(concurrent\.CompletableFuture#(then|accept|apply|run|allOf|anyOf)|(concurrent\.)?\w*(List|Set|Map|Queue|Deque|Stack|Vector)#(<init>|copyOf|containsAll|removeAll|retainAll|equals|addAll|putAll)|Collections#(unmodifiable|sort|reverse|shuffle|max|min|frequency)|Objects#(equals|hash|toString|isNull|nonNull)))/
  # Methods of other code, and `offer(object, time, unit)`.
  @other ~r/^(?!java\.)|#offer\w*\(.*TimeUnit;/
  # What changes a container through a part of it.
  @inside ~r/^java\.util\.(ListIterator#(add|set)|Map\$Entry#setValue)\(/

  @doc """
  Adds `"objects"` and `"receives"` to the `call` nodes of the methods, and
  `:objects`, the names of classes, to the fields that hold objects of a class that their
  type does not tell.
  """
  @spec mark([class]) :: [class]
        when class: %{
               :name => String.t(),
               :fields => [map()],
               :methods => [map()],
               optional(atom()) => term()
             }
  def mark(classes) do
    methods =
      for c <- classes, m <- c.methods, m.access -- ~w(abstract native) == m.access, into: %{} do
        flow = m.control_flow || %{"nodes" => []}
        nodes = flow["nodes"]
        key = "#{c.name}##{m.name}#{m.descriptor}"
        static = for w <- flow["static_writes"] || [], do: Map.put(w, "kind", "write")

        {key,
         %{
           key: key,
           class: c.name,
           nodes: List.to_tuple(nodes),
           all: nodes ++ static,
           names: nodes |> names() |> MapSet.new(),
           whole?: flow["truncated"] == false
         }}
      end

    ctx =
      %{methods: methods, own: MapSet.new(classes, & &1.name), home: nil, known: %{}}
      |> Map.merge(fields(classes, methods))

    # A container may get what another one holds, so a few rounds.
    ctx = filled(containers(methods) ++ Map.keys(ctx.users), ctx, @max_rounds)

    for c <- classes do
      %{
        c
        | methods: Enum.map(c.methods, &marked(&1, c.name, ctx)),
          fields: Enum.map(c.fields, &field(&1, c.name, ctx))
      }
    end
  end

  # What the code writes to each private or final field, each value with its
  # method, and the methods that use each private field that holds a
  # container: only its nest of classes may.
  defp fields(classes, methods) do
    nests = methods |> Map.values() |> Enum.sort_by(& &1.key) |> Enum.group_by(&nest(&1.class))

    fields =
      for c <- classes,
          near = Map.get(nests, nest(c.name), []),
          Enum.all?(near, & &1.whole?),
          f <- c.fields,
          f.annotations == [],
          "private" in f.access or "final" in f.access,
          do: {{c.name, f.name}, f, near}

    writes =
      for {_key, at} <- methods, %{"kind" => "write"} = write <- at.all do
        {{write["class"], write["field"]}, {at, write["value"]}}
      end

    writes = Enum.group_by(writes, &elem(&1, 0), &elem(&1, 1))

    users =
      for {{_class, name} = ref, f, near} <- fields,
          "private" in f.access and is_map_key(writes, ref),
          String.starts_with?(f.descriptor, "Ljava/util/"),
          into: %{},
          do: {ref, Enum.filter(near, &(name in &1.names))}

    %{writes: Map.take(writes, Enum.map(fields, &elem(&1, 0))), users: users}
  end

  # The names of the fields that nodes or values name.
  defp names(values) when is_list(values), do: Enum.flat_map(values, &names/1)

  defp names(%{} = value) do
    static = if key = value["static"], do: [key |> static() |> elem(1)], else: []
    [value["field"] | static] ++ names(Enum.map(~w(on from value of one_of computed), &value[&1]))
  end

  defp names(_value), do: []

  # The containers that the methods make, each by its method and node.
  defp containers(methods) do
    for {_key, %{whole?: true} = at} <- methods,
        {%{"kind" => "create", "class" => "java.util." <> _ = class}, i} <-
          Enum.with_index(Tuple.to_list(at.nodes)),
        class =~ @containers,
        do: {at.key, i}
  end

  # `known` has the objects of each container where all are known; of one
  # that a method puts into a field, only that field may have them.
  defp filled(_open, ctx, 0), do: ctx

  defp filled(open, ctx, rounds) do
    found =
      for of <- open,
          {_home, all} = objects when is_list(all) <- [fill(of, ctx)],
          into: %{},
          do: {of, objects}

    if found == %{},
      do: ctx,
      else: filled(Enum.reject(open, &is_map_key(found, &1)), known(ctx, found), rounds - 1)
  end

  defp known(ctx, found), do: %{ctx | known: Map.merge(ctx.known, found)}

  defp fill({key, i}, ctx) when is_integer(i) do
    at = ctx.methods[key]
    value = %{"node" => i}

    home =
      for %{"kind" => "write", "value" => ^value} = w <- at.all,
          uniq: true,
          do: {w["class"], w["field"]}

    ctx = %{ctx | home: List.first(home)}
    first = first(elem(at.nodes, i), at, ctx, @max_steps)
    {ctx.home, both(first, added([at], &(&1 == value), ctx, @max_steps))}
  end

  defp fill({_class, name} = ref, ctx) do
    ctx = %{ctx | home: ref}
    static = static(ref)
    mine? = &(match?(%{"field" => ^name}, &1) or &1 == static)

    {nil,
     ctx.writes[ref]
     |> all(fn {at, value} -> held(value, at, ctx, @max_steps) end)
     |> both(added(ctx.users[ref], mine?, ctx, @max_steps))}
  end

  defp nest(class), do: class |> String.split("$") |> hd()

  defp marked(%{control_flow: %{"nodes" => nodes, "truncated" => false} = flow} = m, class, ctx) do
    at = ctx.methods["#{class}##{m.name}#{m.descriptor}"]

    receives = receives(nodes, at, ctx)

    nodes =
      for {node, i} <- Enum.with_index(nodes) do
        with nil <- receives[i],
             %{"kind" => "call", "method" => "java.util." <> _}
             when not is_map_key(node, "lambda") <-
               node,
             false <- is_map_key(node, "objects"),
             [_ | _] = found <- result(node, at, ctx, @max_steps),
             [_ | _] = objects <- named(found, at, ctx) do
          Map.put(node, "objects", objects |> Enum.uniq() |> Enum.sort())
        else
          [_ | _] = values -> Map.put(node, "receives", values)
          _ -> node
        end
      end

    %{m | control_flow: %{flow | "nodes" => nodes}}
  end

  defp marked(method, _class, _ctx), do: method

  # What each lambda gets from the method of the JDK that gets it, by its
  # node: nothing for one that several nodes use, as each may run it.
  defp receives(nodes, at, ctx) do
    uses =
      for %{} = node <- nodes,
          {value, n} <- [{node["on"], nil} | Enum.with_index(List.wrap(node["from"]))],
          %{"node" => i} <- one_of(value),
          is_map_key(elem(at.nodes, i), "lambda"),
          do: {i, {node, n}}

    for {i, uses} <- Enum.group_by(uses, &elem(&1, 0), &elem(&1, 1)),
        [sources | _] <- [for({node, n} <- uses, given = given(node)[n], do: given)],
        into: %{} do
      case uses do
        [{node, _n}] -> {i, Enum.map(sources, &value(&1, node, at, ctx))}
        _ -> {i, Enum.map(sources, fn _ -> nil end)}
      end
    end
  end

  defp given(%{"kind" => "call", "method" => key} = node)
       when is_binary(key) and not is_map_key(node, "lambda"),
       do: Given.to(key) || %{}

  defp given(_node), do: %{}

  defp one_of(%{"one_of" => values}), do: values
  defp one_of(value), do: [value]

  # A source as a value of the method; `nil` if it is not known.
  defp value(source, node, at, ctx) do
    with %{"one_of" => []} <- gives(source, node, at, ctx), do: nil
  end

  defp gives(sources, node, at, ctx) when is_list(sources) do
    values = for source <- sources, do: gives(source, node, at, ctx)

    if nil in values,
      do: nil,
      else: values |> Enum.flat_map(&one_of/1) |> any()
  end

  defp gives(:element, node, at, ctx), do: content(node["on"], at, ctx)
  defp gives({:held, n}, node, at, ctx), do: node |> argument(n) |> content(at, ctx)
  defp gives({:argument, n}, node, _at, _ctx), do: argument(node, n)

  defp gives({:returned, n}, node, at, ctx) do
    case node |> gave(n, at, ctx) |> named(at, ctx) do
      :unknown -> nil
      values -> any(values)
    end
  end

  defp gives(nil, _node, _at, _ctx), do: nil

  defp any(values) do
    case values |> Enum.uniq() |> Enum.sort() do
      [] -> %{"one_of" => []}
      [value] -> value
      values -> %{"one_of" => values}
    end
  end

  defp argument(node, n), do: node["from"] |> List.wrap() |> Enum.at(n)

  # A container that the method makes holds what the code puts there; any
  # other value tells by itself what it holds.
  defp content(%{"one_of" => values}, at, ctx) do
    values = Enum.map(values, &content(&1, at, ctx))
    if nil in values, do: nil, else: values |> Enum.flat_map(&one_of/1) |> any()
  end

  defp content(%{"node" => i} = value, at, ctx) do
    with %{"kind" => "create"} <- elem(at.nodes, i),
         found when is_list(found) <- held(value, at, ctx, @max_steps),
         objects when is_list(objects) <- named(found, at, ctx),
         do: any(objects),
         else: (_ -> value)
  end

  defp content(value, _at, _ctx), do: value

  # What the function that is argument `n` returns, other than what it got
  # from itself.
  defp gave(node, n, at, ctx) do
    objects = fn
      :element -> held(node["on"], at, ctx, @max_steps)
      {:held, n} -> node |> argument(n) |> held(at, ctx, @max_steps)
      {:argument, n} -> node |> argument(n) |> itself(at, ctx, @max_steps)
      {:returned, ^n} -> []
      _ -> :unknown
    end

    got = for sources <- given(node)[n] || [], do: sources |> List.wrap() |> gets(objects)
    node |> argument(n) |> itself(at, ctx, @max_steps) |> returned(got, ctx, @max_steps)
  end

  defp gets([], _objects), do: :unknown
  defp gets(sources, objects), do: all(sources, objects)

  defp field(field, class, ctx) do
    type = field.descriptor |> String.slice(1..-2//1) |> String.replace("/", ".")
    value = %{"static" => class <> "#" <> field.name}

    found =
      cond do
        String.starts_with?(type, "java.util.") -> held(value, nil, ctx, @max_steps)
        "static" in field.access -> resolved(value, ctx, @max_steps)
        true -> :unknown
      end

    with [_ | _] <- found,
         [_ | _] = objects <- named(found, nil, ctx),
         names = objects |> Enum.map(& &1["class"]) |> Enum.uniq() |> Enum.sort(),
         true <- names != [type] do
      Map.put(field, :objects, names)
    else
      _ -> field
    end
  end

  # The objects as values of the method, those of others by their class.
  defp named(found, at, ctx) do
    all(found, fn
      {^at, value} when at != nil ->
        if is_map_key(value, "computed"), do: :unknown, else: [value]

      {_other, %{"class" => _} = value} ->
        [value]

      {_other, %{"static" => _} = value} ->
        value |> resolved(ctx, @max_steps - 1) |> named(nil, ctx)

      {other, %{"node" => i}} ->
        created(elem(other.nodes, i), ctx)

      _ ->
        :unknown
    end)
  end

  defp created(%{"kind" => "create", "class" => class}, ctx),
    do: if(class in ctx.own, do: [%{"class" => class}], else: :unknown)

  defp created(_node, _ctx), do: :unknown

  defp all(:unknown, _fun), do: :unknown

  defp all(values, fun) do
    Enum.reduce_while(values, [], fn value, acc ->
      case fun.(value) do
        :unknown -> {:halt, :unknown}
        found -> {:cont, acc ++ found}
      end
    end)
  end

  defp both(:unknown, _), do: :unknown
  defp both(_, :unknown), do: :unknown
  defp both(a, b), do: a ++ b

  # The objects that a value is, each with its method: `:unknown` unless
  # all are known.
  defp itself(_value, _at, _ctx, 0), do: :unknown
  defp itself(nil, _at, _ctx, _steps), do: :unknown
  defp itself(%{"constant" => _}, _at, _ctx, _steps), do: []

  defp itself(%{"one_of" => values}, at, ctx, steps),
    do: all(values, &itself(&1, at, ctx, steps - 1))

  defp itself(%{"node" => i} = value, at, ctx, steps) do
    node = elem(at.nodes, i)

    with true <- node["kind"] == "call" and not is_map_key(node, "lambda"),
         [_ | _] = found <- result(node, at, ctx, steps - 1),
         do: found,
         else: (_ -> [{at, value}])
  end

  defp itself(value, at, _ctx, _steps), do: [{at, value}]

  # The objects in the container that a value is.
  defp held(_value, _at, _ctx, 0), do: :unknown

  defp held(%{"one_of" => values}, at, ctx, steps),
    do: all(values, &held(&1, at, ctx, steps - 1))

  defp held(%{"field" => name, "of" => %{"this" => true}}, at, ctx, _steps),
    do: contents({at.class, name}, ctx)

  defp held(%{"static" => key}, _at, ctx, _steps), do: contents(static(key), ctx)

  defp held(%{"node" => i}, at, ctx, steps) do
    case elem(at.nodes, i) do
      %{"kind" => "create"} ->
        contents({at.key, i}, ctx)

      %{"kind" => "call"} = node when not is_map_key(node, "lambda") ->
        result(node, at, ctx, steps - 1)

      _ ->
        :unknown
    end
  end

  defp held(_value, _at, _ctx, _steps), do: :unknown

  # What the constructor of a container puts there.
  defp first(%{"from" => [value | _], "class" => class} = node, at, ctx, steps) do
    cond do
      class =~ ~r/AtomicReference$/ -> itself(value, at, ctx, steps - 1)
      to_string(node["method"]) =~ "(I" or is_map_key(value || %{}, "constant") -> []
      true -> held(value, at, ctx, steps - 1)
    end
  end

  defp first(_node, _at, _ctx, _steps), do: []

  defp contents(of, %{home: home} = ctx) do
    case ctx.known[of] do
      {at, objects} when at in [nil, home] -> objects
      _ -> :unknown
    end
  end

  # What the code writes to a static field; any other value is itself.
  defp resolved(%{"static" => key}, ctx, steps) when steps > 0 do
    case ctx.writes[static(key)] do
      nil -> :unknown
      writes -> all(writes, fn {at, value} -> itself(value, at, ctx, steps - 1) end)
    end
  end

  defp resolved(_value, _ctx, _steps), do: :unknown

  defp static({class, name}), do: %{"static" => class <> "#" <> name}
  defp static(key), do: key |> String.split("#", parts: 2) |> List.to_tuple()

  # What the methods add to a container, `:unknown` if it leaves them.
  defp added(users, mine?, ctx, steps) do
    all(users, fn at ->
      if Enum.any?(at.all, &lost?/1),
        do: :unknown,
        else: all(at.all, &change(&1, at, mine?, ctx, steps))
    end)
  end

  defp home?(%{"kind" => "write", "class" => class, "field" => name}, %{home: home}),
    do: {class, name} == home

  defp home?(_node, _ctx), do: false

  # Whether a node may change or hand on the container without the flow
  # telling that it is this one.
  defp lost?(%{"method" => "java.util." <> _ = key} = node) do
    key =~ @inside or
      (match?(%{"on" => nil}, node) and name(key) in (@adds ++ @adds_all ++ @changes))
  end

  defp lost?(%{"method" => key, "from" => from}) when is_binary(key),
    do: nil in from and key =~ ~r/\(.*Ljava\/util\/.*\)/

  defp lost?(_node), do: false

  defp change(node, at, mine?, ctx, steps) do
    from = List.wrap(node["from"])

    cond do
      not deep?(node, mine?) -> []
      home?(node, ctx) -> []
      is_map_key(node, "lambda") or not is_binary(node["method"]) -> :unknown
      not mine?.(node["on"]) -> if read?(node, from, mine?), do: [], else: :unknown
      deep?(%{"from" => from}, mine?) -> :unknown
      true -> change_on(node, at, ctx, steps)
    end
  end

  defp read?(node, from, mine?), do: Enum.any?(from, mine?) and node["method"] =~ @reads

  defp change_on(%{"method" => key} = node, at, ctx, steps) do
    name = name(key)
    last = List.last(node["from"] || [])

    cond do
      name in @changes or key =~ @other ->
        :unknown

      name in @adds ->
        itself(last, at, ctx, steps)

      name in @adds_all ->
        held(last, at, ctx, steps)

      name == "computeIfAbsent" ->
        last |> itself(at, ctx, steps) |> returned([], ctx, steps)

      true ->
        []
    end
  end

  # Whether a value, or one that it is made of, is the container.
  defp deep?(node, mine?),
    do: Enum.any?([node["on"], node["value"] | List.wrap(node["from"])], &within?(&1, mine?))

  defp within?(%{} = value, mine?) do
    mine?.(value) or within?(value["of"], mine?) or
      Enum.any?((value["one_of"] || []) ++ (value["computed"] || []), &within?(&1, mine?))
  end

  defp within?(_value, _mine?), do: false

  # The objects that the result of a call is one of, or holds.
  defp result(_node, _at, _ctx, 0), do: :unknown

  defp result(%{"method" => "java.util." <> _ = key} = node, at, ctx, steps) do
    from = List.wrap(node["from"])
    its = &itself(&1, at, ctx, steps - 1)
    function = List.first(from, node["on"])

    cond do
      key =~ @made -> node |> arguments() |> all(its)
      key =~ @made_map -> from |> Enum.drop(1) |> Enum.take_every(2) |> all(its)
      key =~ @passed -> held(List.first(from), at, ctx, steps - 1)
      key =~ @checked -> from |> Enum.take(if key =~ "Else", do: 2, else: 1) |> all(its)
      key =~ @called -> its.(function) |> returned([], ctx, steps - 1)
      true -> taken(name(key), node, at, ctx, steps - 1)
    end
  end

  defp result(_node, _at, _ctx, _steps), do: :unknown

  defp taken(name, %{"on" => on, "method" => key} = node, at, ctx, steps) do
    last = List.last(node["from"] || [])

    cond do
      # Not `remove(Object)`, which tells whether it was there.
      name in @taken and not String.ends_with?(key, ")Z") ->
        held(on, at, ctx, steps)

      name in @taken_or ->
        both(held(on, at, ctx, steps), itself(last, at, ctx, steps))

      name in @mapped ->
        last |> itself(at, ctx, steps) |> returned([held(on, at, ctx, steps)], ctx, steps)

      true ->
        :unknown
    end
  end

  defp taken(_name, _node, _at, _ctx, _steps), do: :unknown

  # The arguments of a call, those of an array that it fills one by one; an
  # array from elsewhere may change.
  defp arguments(%{"method" => key} = call) do
    case {key =~ "([", call["from"]} do
      {true, [%{"computed" => values}]} -> values
      {false, [_ | _] = values} -> values
      {false, nil} -> []
      _ -> :unknown
    end
  end

  # What lambdas and method references return: `PortA::new`,
  # `x -> new PortA()`, `x -> (Port) x`, with the objects `given` for each
  # of their parameters.
  defp returned(functions, given, ctx, steps) do
    all(functions, fn
      {_at, %{"static" => _} = value} ->
        value |> resolved(ctx, steps) |> returned(given, ctx, steps - 1)

      {at, %{"node" => i}} ->
        returns(elem(at.nodes, i), given, ctx, steps)

      _ ->
        :unknown
    end)
  end

  defp returns(%{"constructor" => true, "method" => key}, _given, _ctx, _steps),
    do: [{nil, %{"class" => key |> String.split("#") |> hd()}}]

  defp returns(%{"lambda" => true, "method" => key} = lambda, given, ctx, steps) do
    with %{whole?: true} = body <- ctx.methods[key],
         [_ | _] = values <- for(%{"kind" => "return"} = n <- body.all, do: n["value"]) do
      all(values, fn
        %{"parameter" => i} when not is_map_key(lambda, "from") -> Enum.at(given, i, :unknown)
        value -> itself(value, body, ctx, steps - 1)
      end)
    else
      _ -> :unknown
    end
  end

  defp returns(_node, _given, _ctx, _steps), do: :unknown

  defp name(key), do: key |> String.split(["#", "("]) |> Enum.at(1)
end
