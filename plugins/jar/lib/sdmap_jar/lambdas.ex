# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJar.Lambdas do
  @moduledoc """
  Where the lambdas and method references that a method makes run.

  The code writes a lambda where it makes it, which says neither when it
  runs nor that it does. The control flow tells where its value goes (the
  `on`, `from` and `value` of the nodes):

    * **Called here.** `Runnable r = () -> a(); b(); r.run();`: the node of
      `r.run()` names the lambda's code. If one of several lambdas may be
      the one called, the node lists them as `handed`.
    * **Given away.** A call whose code is not in the source counts as
      running what it gets. A method of the source runs it only if its own
      code calls it or gives it away: of `fold(ok, err)`, what `fold` calls.
    * **Lazy.** An operator of a stream that gives a stream runs nothing:
      its lambda runs at the call that ends the stream. If the method does
      something else before that call, the lambda's node says so (`runs`).
    * **Later.** An object of the JDK that runs its code only when asked to
      (`new Thread(λ)`, see `SdmapJavaArchive.Later`), or a new collection
      that gets it, runs it if the method goes on with the object: starts
      it, reads it, or gives it away. A future that nothing in sight
      completes runs none of its callbacks, and an executor of the source
      that ignores its task runs none.
    * **After a failure.** What runs only if something fails
      (`exceptionally(λ)`) counts as only kept.
    * **Only kept.** A lambda that the method just stores in a field, in a
      collection there or in an object, or gives to code that does no more:
      its node has `kept: true`, and the link to its code `handed: true`.
    * **Never run.** One that the control flow shows to go nowhere: to a
      method of the source that does not use it, into a field that no code
      reads (see `SdmapJar.Unread`), to `hashCode()`, or into a stream that
      no call ends. Its node has `kept: true`, and there is no link.

  In doubt a lambda counts as run: if the method returns it, if the control
  flow does not show where it goes (as in an array), or if the method goes
  on to use the field or the object that it stores the lambda in.
  """

  alias SdmapJar.Unread
  alias SdmapJavaArchive.{Descriptor, Hierarchy, Holders, Later}

  @typedoc "The methods of the source, the methods that stand in for each, and the fields."
  @type t :: %{
          hierarchy: Hierarchy.t(),
          methods: %{Hierarchy.ref() => map()},
          classes: %{String.t() => true},
          overriders: %{Hierarchy.ref() => [Hierarchy.ref()]},
          fields: Unread.t()
        }

  # What a call on a lambda does not run: the methods of every object.
  @of_objects ~w(equals getClass hashCode toString)
  @adders Unread.adders()
  # The types of `java.util` that hold what the JDK's factories get.
  @holders ~w(Collection Comparator Deque List Map Map$Entry Queue Set)
  @future "java.util.concurrent.Complet"
  @executor "java.util.concurrent.Executor"
  # What a call on a collection does not run, next to what adds to it.
  @sizes ~w(clear contains isEmpty size)
  @max_depth 8

  @doc "What `flow/3` needs to know of `classes`."
  @spec read([map()], Hierarchy.t(), [Hierarchy.overriding()]) :: t()
  def read(classes, hierarchy, overrides) do
    overriders =
      Enum.group_by(overrides, fn {_, to, _, _} -> to end, fn {from, _, _, _} -> from end)

    methods = for c <- classes, m <- c.methods, into: %{}, do: {{c.name, m.name, m.descriptor}, m}
    fields = Unread.read(classes)

    %{
      hierarchy: hierarchy,
      methods: methods,
      classes: Map.new(classes, &{&1.name, true}),
      overriders: overriders,
      fields: fields
    }
  end

  @doc """
  The control flow of a method with what the rules add to its nodes, and
  the keys of the methods that only lambdas lead to: of those that the
  method just keeps, and of those that never run. `lambdas` are the
  lambdas of the method: the code of each and the interface method that it
  implements.
  """
  @spec flow(map() | nil, [{Hierarchy.ref(), Hierarchy.ref()}], t()) ::
          {map() | nil, MapSet.t(String.t()), MapSet.t(String.t())}
  def flow(%{"nodes" => nodes} = flow, [_ | _] = lambdas, known) do
    signatures =
      for {code, {_class, name, descriptor}} <- lambdas,
          {:ok, target} <- [Hierarchy.resolve(known.hierarchy, code)],
          into: MapSet.new(),
          do: {key(target), name <> descriptor}

    ctx = Map.merge(known, %{nodes: List.to_tuple(nodes), signatures: signatures})
    nodes = Enum.map(nodes, &called(&1, ctx))
    static = for write <- flow["static_writes"] || [], do: Map.put(write, "kind", "write")
    ctx = within(ctx, nodes ++ static)

    nodes =
      for {node, i} <- Enum.with_index(nodes),
          do: if(node["lambda"] == true, do: placed(node, i, ctx), else: node)

    ranks =
      for {%{"kind" => "call", "method" => key} = n, i} <- Enum.with_index(nodes), reduce: %{} do
        acc ->
          rank = rank(n, i, flow, ctx)
          Map.update(acc, key, rank, &max(&1, rank))
      end

    [never, kept] = for r <- [0, 1], do: for({key, ^r} <- ranks, into: MapSet.new(), do: key)
    {%{flow | "nodes" => nodes}, kept, never}
  end

  def flow(flow, _lambdas, _known), do: {flow, MapSet.new(), MapSet.new()}

  # Of several nodes that name a method, the one that runs it most counts.
  defp rank(%{"kept" => true}, i, flow, ctx) do
    if flow["truncated"] or not never?(%{"node" => i}, ctx, @max_depth), do: 1, else: 0
  end

  defp rank(_node, _i, _flow, _ctx), do: 2

  # A call on a lambda of the method names its code.
  defp called(%{"kind" => "call", "method" => key, "on" => on} = node, ctx)
       when is_binary(key) and not is_map_key(node, "lambda") do
    [_class, signature] = String.split(key, "#", parts: 2)
    values = one_of(on)

    lambdas =
      for %{"node" => i} <- values,
          %{"lambda" => true, "method" => code} = lambda <- [node(ctx, i)],
          MapSet.member?(ctx.signatures, {code, signature}),
          do: lambda

    case lambdas do
      [] -> node
      [lambda] when length(values) == 1 -> call_of(node, lambda)
      _ -> Map.put(node, "handed", lambdas |> Enum.map(& &1["method"]) |> Enum.uniq())
    end
  end

  defp called(node, _ctx), do: node

  # The code gets what the lambda captured before the arguments.
  defp call_of(node, lambda) do
    # An object that it is called on is no argument.
    [_class, _name, descriptor] = parts(lambda["method"])
    count = descriptor |> parameters() |> length()
    from = Enum.take(List.wrap(lambda["from"]) ++ List.wrap(node["from"]), -count)

    node
    |> Map.drop(["standard_library", "from"])
    |> Map.merge(Map.take(lambda, ["method", "dispatch"]))
    |> Map.merge(if(from == [], do: %{}, else: %{"from" => from}))
  end

  defp placed(node, i, ctx) do
    if shown_run?(i, ctx, @max_depth) do
      case ends(i, ctx) do
        nil -> node
        at -> Map.put(node, "runs", at)
      end
    else
      Map.put(node, "kept", true)
    end
  end

  # ---- Whether a value runs ----

  # Whether the nodes of `ctx` run the code that a value holds.
  defp runs?(_value, _ctx, 0), do: true

  defp runs?(value, ctx, depth),
    do: Enum.any?(busy(value, ctx), fn {node, i} -> run?(node, i, value, ctx, depth - 1) end)

  # Whether the result of node `i` runs, as far as the nodes show where it
  # goes.
  defp shown_run?(i, ctx, depth) do
    value = %{"node" => i}
    uses(value, ctx) == [] or runs?(value, ctx, depth)
  end

  # The nodes that get a value.
  defp uses(value, ctx), do: Map.get(ctx.uses, value, [])

  # What the rules read of the nodes of a method, with the nodes that get
  # each value and whether one gets a value that the control flow does not
  # know.
  defp within(ctx, nodes) do
    uses =
      for {node, i} <- nodes |> Enum.with_index() |> Enum.reverse(),
          value <- node |> places() |> values() |> Enum.uniq(),
          reduce: %{},
          do: (uses -> Map.update(uses, value, [{node, i}], &[{node, i} | &1]))

    ctx =
      Map.merge(ctx, %{
        nodes: List.to_tuple(nodes),
        uses: uses,
        classes_of: Unread.classes(nodes),
        unknown?: Enum.any?(nodes, &unknown?/1),
        pending: MapSet.new()
      })

    ctx = Map.merge(ctx, %{busy: all_busy(ctx), read: read(nodes, uses)})

    futures =
      for {%{"on" => %{"node" => i}, "method" => @future <> _}, _} <- Enum.with_index(nodes),
          uniq: true,
          do: i

    futures |> Enum.sort() |> Enum.reduce(ctx, &pending/2)
  end

  # The nodes that get an object which keeps code, without the calls on it
  # that run none.
  defp busy(value, ctx), do: Map.get(ctx.busy, value) || uses(value, ctx)

  defp all_busy(ctx) do
    for {%{"node" => i} = value, nodes} <- ctx.uses,
        node = node(ctx, i),
        collection?(node) or keeper(node) != nil,
        into: %{} do
      {value, Enum.reject(nodes, fn {node, _} -> resting?(node, value, ctx) end)}
    end
  end

  defp resting?(%{"on" => value, "method" => key} = node, value, ctx) when is_binary(key),
    do: rests?(value, method_name(key), ctx) and not holds?(node["from"], value)

  defp resting?(_node, _value, _ctx), do: false

  # The nodes that use what each field keeps, other than to add to it.
  defp read(nodes, uses) do
    for node <- nodes,
        node["kind"] != "write",
        value <- [node["on"], node["value"] | List.wrap(node["from"])],
        field = field(value),
        uniq: true do
      {field, value}
    end
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Map.new(fn {field, values} ->
      {field, for(value <- values, {node, i} <- uses[value] || [], used?(node), do: i)}
    end)
  end

  defp used?(%{"kind" => "write"}), do: false

  defp used?(%{"method" => key}) when is_binary(key),
    do: method_name(key) not in @adders and method_name(key) not in @of_objects

  defp used?(_node), do: true

  defp places(node), do: [node["on"], node["value"], node["from"]]

  defp values(values) when is_list(values), do: Enum.flat_map(values, &values/1)
  defp values(%{"one_of" => values}), do: values(values)
  defp values(%{"computed" => values}), do: values(values)
  defp values(value), do: [value]

  defp run?(%{"kind" => "return"}, _i, _value, _ctx, _depth), do: true

  defp run?(%{"kind" => "write", "field" => field}, i, _value, ctx, _depth),
    do: read?(field, i, ctx)

  defp run?(%{"method" => key} = node, i, value, ctx, depth) when is_binary(key) do
    at = for {given, n} <- Enum.with_index(List.wrap(node["from"])), holds?(given, value), do: n

    (holds?(node["on"], value) and not rests?(value, method_name(key), ctx)) or
      (at != [] and (node["lambda"] == true or given?(node, i, at, ctx, depth)))
  end

  defp run?(_node, _i, _value, _ctx, _depth), do: false

  # Whether a call of the method `name` on an object runs none of the code in it.
  defp rests?(value, name, ctx) do
    name in @of_objects or
      case value do
        %{"node" => i} ->
          node = node(ctx, i)

          (collection?(node) and (name in @adders or name in @sizes)) or
            Later.still?(keeper(node), name)

        _ ->
          false
      end
  end

  defp collection?(%{"kind" => "create", "class" => "java.util." <> _ = class}),
    do: Holders.created?(class) and class =~ ~r/(List|Set|Queue|Deque|Stack|Vector)$/

  defp collection?(_node), do: false

  defp keeper(%{"method" => key}) when is_binary(key), do: Later.keeper(key)
  defp keeper(_node), do: nil

  # The object that keeps what a call gets as an argument, if it runs that
  # only later: what the call makes, or the collection that it adds to.
  defp kept_by(%{"method" => key, "on" => %{"node" => on} = value} = node, i, ctx) do
    if method_name(key) in @adders and collection?(node(ctx, on)),
      do: value,
      else: if(keeper(node), do: %{"node" => i})
  end

  defp kept_by(node, i, _ctx), do: if(keeper(node), do: %{"node" => i})

  # Whether a call runs what it gets as the arguments `at`.
  defp given?(node, i, at, ctx, depth) do
    case target(node, ctx) do
      nil ->
        outside?(node, i, at, ctx, depth)

      target ->
        case at |> Enum.map(&parameter(target, &1, ctx, depth)) |> Enum.max() do
          :ran -> true
          :kept -> goes_on?(node, i, ctx, depth)
          :ignored -> false
        end
    end
  end

  # The method of the source that a call runs, on an object of the class
  # that the method makes; nil for one that is not in the source.
  defp target(%{"method" => key} = node, ctx) do
    [class, name, descriptor] = parts(key)
    own({made(node["on"], ctx) || class, name, descriptor}, ctx)
  end

  defp own(ref, ctx) do
    with {:ok, target} <- Hierarchy.resolve(ctx.hierarchy, ref),
         nil <- Hierarchy.inherited(ctx.hierarchy, target),
         do: target,
         else: (_ -> nil)
  end

  # The class of an object of the source that the method makes.
  defp made(%{"node" => i}, ctx) do
    with %{"kind" => "create", "class" => class} <- node(ctx, i),
         true <- is_map_key(ctx.classes, class),
         do: class,
         else: (_ -> nil)
  end

  defp made(_value, _ctx), do: nil

  # Whether a call of code that is not in the source runs what it gets.
  defp outside?(%{"method" => key} = node, i, at, ctx, depth) do
    [class, name, descriptor] = parts(key)
    kept_in = if name in @adders, do: field(node["on"])
    keeper = kept_by(node, i, ctx)

    cond do
      possible?(key, at) or lost?(node, at, ctx, depth) -> false
      keeper != nil -> runs?(keeper, ctx, depth)
      kept_in != nil -> read?(kept_in, i, ctx)
      stream?(class, descriptor) -> runs?(%{"node" => i}, ctx, depth)
      holder?(node, descriptor) -> shown_run?(i, ctx, depth)
      true -> true
    end
  end

  # Whether a call runs what it gets only if something fails.
  defp possible?(key, at), do: Enum.all?(at, &(Later.only_on(key, &1) in [:error, :rejected]))

  # Whether a call of code that is not in the source never runs what it gets.
  defp lost?(node, at, ctx, depth),
    do: waits?(node, at, ctx) or dropped?(node, ctx, depth)

  # Whether a call adds callbacks for the result of a future that the code in
  # sight never gives one.
  defp waits?(%{"method" => key} = node, at, ctx),
    do: Enum.all?(at, &(Later.only_on(key, &1) == :result)) and pending?(node["on"], ctx)

  defp pending?(%{"node" => i}, ctx), do: MapSet.member?(ctx.pending, i)
  defp pending?(_value, _ctx), do: false

  # Adds node `i` if it gives such a future. The nodes before it are known.
  defp pending(i, ctx) do
    node = node(ctx, i)
    value = %{"node" => i}

    if (Later.open?(node) or derived?(node, ctx) or returned?(node, ctx)) and
         Enum.all?(uses(value, ctx), fn {node, _i} -> no_result?(node, value) end),
       do: %{ctx | pending: MapSet.put(ctx.pending, i)},
       else: ctx
  end

  defp no_result?(%{"kind" => "return"}, _value), do: true
  defp no_result?(%{"lambda" => true}, _value), do: false

  defp no_result?(%{"on" => value, "method" => key} = node, value) when is_binary(key),
    do: Later.resultless?(key) and not holds?(node["from"], value)

  defp no_result?(_node, _value), do: false

  defp derived?(%{"method" => key} = node, ctx) when is_binary(key),
    do: Later.only_on(key, 0) == :result and pending?(node["on"], ctx)

  defp derived?(_node, _ctx), do: false

  # A method of the source that gives a future which it just makes.
  defp returned?(%{"kind" => "call", "method" => key} = node, ctx) when is_binary(key) do
    with {_, _, _} = target <- target(node, ctx),
         nil <- ctx.overriders[target],
         %{control_flow: %{"nodes" => nodes, "truncated" => false}} <- ctx.methods[target],
         [%{"node" => i} = value] <- for(%{"kind" => "return"} = n <- nodes, do: n["value"]) do
      Later.open?(Enum.at(nodes, i)) and
        Enum.all?(nodes, &(&1["kind"] == "return" or value not in values(places(&1))))
    else
      _ -> false
    end
  end

  defp returned?(_node, _ctx), do: false

  # Whether the executor that a call gives its code to is one of the source
  # that does not use it: `supplyAsync(this::load, task -> {})`.
  defp dropped?(%{"method" => key} = node, ctx, depth) do
    [_class, _name, descriptor] = parts(key)

    descriptor
    |> parameters()
    |> Enum.zip(List.wrap(node["from"]))
    |> Enum.any?(fn {type, value} -> type == @executor and drops?(value, ctx, depth) end)
  end

  defp drops?(%{"node" => i} = value, ctx, depth) do
    case node(ctx, i) do
      %{"lambda" => true, "method" => key} = lambda ->
        target = key |> parts() |> List.to_tuple() |> own(ctx)
        target != nil and ignores?(target, length(List.wrap(lambda["from"])), ctx, depth)

      _ ->
        class = made(value, ctx)
        target = class && own({class, "execute", "(Ljava/lang/Runnable;)V"}, ctx)
        target != nil and ignores?(target, 0, ctx, depth)
    end
  end

  defp drops?(_value, _ctx, _depth), do: false

  defp ignores?(target, n, ctx, depth), do: parameter(target, n, ctx, depth) == :ignored

  # What a method of the source does with its parameter `n`, in the order
  # of the atoms. One without code runs it if all that stand in for it do.
  # The control flow does not follow the elements of an array.
  defp parameter({_class, _name, descriptor} = ref, n, ctx, depth) do
    array? = descriptor |> parameters() |> Enum.at(n, "") |> String.ends_with?("[]")

    case not array? && ctx.methods[ref] do
      %{control_flow: %{"nodes" => nodes, "truncated" => false}} ->
        use_of(%{"parameter" => n}, within(ctx, nodes), depth)

      %{control_flow: nil} when depth > 0 ->
        (ctx.overriders[ref] || [])
        |> Enum.map(&parameter(&1, n, ctx, depth - 1))
        |> Enum.min(fn -> :ran end)

      _ ->
        :ran
    end
  end

  defp use_of(value, ctx, depth) do
    cond do
      ctx.unknown? -> :ran
      runs?(value, ctx, depth) -> :ran
      uses(value, ctx) == [] -> :ignored
      true -> :kept
    end
  end

  # Whether a node gets a value that the control flow does not know.
  defp unknown?(%{"on" => nil}), do: true
  defp unknown?(node), do: nil in List.wrap(node["from"])

  # Whether the method goes on to use the object that call `i` stores a
  # lambda in: the one it is made on, the one it creates, or its result.
  defp goes_on?(%{"method" => key} = node, i, ctx, depth) do
    on = node["on"]

    (is_map(on) and not is_map_key(on, "this") and
       Enum.any?(uses(on, ctx), fn {node, j} ->
         j != i and node["kind"] != "write" and node["method"] != key and
           not (is_binary(node["method"]) and method_name(node["method"]) in @of_objects)
       end)) or
      runs?(%{"node" => i}, ctx, depth)
  end

  # Whether a node other than `i` uses what a field keeps.
  defp read?(field, i, ctx), do: Enum.any?(ctx.read[field] || [], &(&1 != i))

  # A call that gives a stream, which no call ends yet.
  defp stream?(class, descriptor) do
    String.starts_with?(class, "java.util.stream.") and
      String.contains?(descriptor, ")Ljava/util/stream/")
  end

  # A call that gives a collection or a comparator of what it gets.
  defp holder?(node, descriptor) do
    case String.split(descriptor, ")Ljava/util/") do
      [_, type] -> node["on"] == nil and String.trim_trailing(type, ";") in @holders
      _ -> false
    end
  end

  # ---- Whether a value goes nowhere ----

  # Whether nothing can run a value: each node that gets it does nothing
  # with it, now or later.
  defp never?(_value, _ctx, 0), do: false

  defp never?(value, ctx, depth) do
    not ctx.unknown? and
      Enum.all?(busy(value, ctx), fn {node, i} -> ignored?(node, i, value, ctx, depth - 1) end)
  end

  defp ignored?(%{"kind" => "write", "field" => name}, _i, _value, ctx, _depth),
    do: Unread.all?(ctx.fields.unread, ctx.classes_of, name)

  defp ignored?(%{"method" => key} = node, i, value, ctx, depth) when is_binary(key) do
    at = for {given, n} <- Enum.with_index(List.wrap(node["from"])), holds?(given, value), do: n

    cond do
      holds?(node["value"], value) or node["lambda"] == true -> false
      holds?(node["on"], value) -> at == [] and rests?(value, method_name(key), ctx)
      true -> unused?(node, i, at, ctx, depth)
    end
  end

  defp ignored?(_node, _i, _value, _ctx, _depth), do: false

  # Whether a call does nothing with what it gets as the arguments `at`. A
  # dispatched one may run code that is not in the source.
  defp unused?(%{"dispatch" => true}, _i, _at, _ctx, _depth), do: false

  defp unused?(node, i, at, ctx, depth) do
    case target(node, ctx) do
      nil -> lost?(node, at, ctx, depth) or unread?(node, i, ctx, depth)
      target -> Enum.all?(at, &ignores?(target, &1, ctx, depth))
    end
  end

  # Whether nothing runs what a call of code that is not in the source keeps.
  defp unread?(%{"method" => key} = node, i, ctx, depth) do
    [class, name, descriptor] = parts(key)
    kept_in = field(node["on"])
    keeper = if stream?(class, descriptor), do: %{"node" => i}, else: kept_by(node, i, ctx)

    cond do
      keeper != nil -> never?(keeper, ctx, depth)
      not String.starts_with?(class, "java.util.") or name not in @adders -> false
      kept_in == nil or uses(%{"node" => i}, ctx) != [] -> false
      true -> Unread.all?(ctx.fields.own, ctx.classes_of, kept_in)
    end
  end

  # ---- Streams ----

  # The call that ends the stream whose operator gets lambda `i`, if the
  # method makes other calls before it.
  defp ends(i, ctx) do
    value = %{"node" => i}

    with [first] <- for({n, j} <- calls(value, ctx), holds?(n["from"], value), do: j),
         last when last != first <- last(first, ctx),
         true <- Enum.any?(first..last, &other?(node(ctx, &1))) do
      last
    else
      _ -> nil
    end
  end

  defp last(j, ctx) do
    with [_, descriptor] <- String.split(node(ctx, j)["method"], ")"),
         "Ljava/util/stream/" <> _ <- descriptor,
         [next] <-
           for({n, k} <- calls(%{"node" => j}, ctx), n["on"] == %{"node" => j}, k > j, do: k) do
      last(next, ctx)
    else
      _ -> j
    end
  end

  defp other?(%{"kind" => "call", "method" => key} = node) when is_binary(key),
    do: node["lambda"] != true and not String.starts_with?(key, "java.util.stream.")

  defp other?(_node), do: false

  # The calls that get a value.
  defp calls(value, ctx),
    do:
      for(
        {%{"kind" => "call", "method" => key}, _} = use when is_binary(key) <- uses(value, ctx),
        do: use
      )

  # ---- Values ----

  defp holds?(value, value), do: true
  defp holds?(values, value) when is_list(values), do: Enum.any?(values, &holds?(&1, value))
  defp holds?(%{"one_of" => values}, value), do: holds?(values, value)
  defp holds?(%{"computed" => values}, value), do: holds?(values, value)
  defp holds?(_other, _value), do: false

  defp one_of(%{"one_of" => values}) when is_list(values), do: values
  defp one_of(value), do: [value]

  # The name of the field that a value is.
  defp field(%{"field" => name}), do: name
  defp field(%{"static" => field}), do: field |> String.split("#") |> List.last()
  defp field(_value), do: nil

  defp node(%{nodes: nodes}, i) when i < tuple_size(nodes), do: elem(nodes, i)
  defp node(_ctx, _i), do: nil

  defp parts(key), do: Regex.run(~r/^([^#]*)#([^(]*)(.*)$/s, key, capture: :all_but_first)
  defp method_name(key), do: key |> parts() |> Enum.at(1)

  defp parameters(descriptor) do
    case Descriptor.method(descriptor) do
      {:ok, {parameters, _returns}} -> parameters
      :error -> []
    end
  end

  defp key({class, name, descriptor}), do: "#{class}##{name}#{descriptor}"
end
