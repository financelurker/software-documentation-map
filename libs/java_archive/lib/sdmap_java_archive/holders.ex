# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaArchive.Holders do
  @moduledoc """
  What the objects of the JDK hold: collections, maps, streams, `Optional`,
  the results of tasks (`Future`, `CompletableFuture`, `ForkJoinTask`),
  queues, `AtomicReference`, `ThreadLocal` and the like.

  For a call on such an object, `result/1` tells where the objects come
  from that its result holds or is one of, and `added/1` what the call puts
  into the object. A source is one of `SdmapJavaArchive.Given`, or

    * `:arguments`: each argument, `:values`: every second one (`Map.of`);
    * `:results`: what each argument holds (`anyOf(first, second)`);
    * `:called`: what the object returns that the method is called on
      (`Callable.call()`);
    * `{:each_returned, n}`: what the functions in the collection that is
      argument `n` return (`invokeAll(tasks)`).
  """

  alias SdmapJavaArchive.{Descriptor, Given}

  @type source ::
          Given.source()
          | :arguments
          | :values
          | :results
          | :called
          | {:each_returned, non_neg_integer()}

  @created ~r/^java\.(lang\.ThreadLocal|util\.(concurrent\.)?(\w*(List|Set|Map|Queue|Deque|Stack|Vector|Hashtable)|atomic\.Atomic\w*Reference(Array)?|CompletableFuture|FutureTask|ExecutorCompletionService|Exchanger|SubmissionPublisher))$/
  @platform ~r/^java\.(util\.|lang\.ThreadLocal#)/

  @made ~r/^java\.util\.((List|Set|stream\.Stream|Optional)#of(Nullable)?|Arrays#asList|Collections#singleton(List)?|concurrent\.CompletableFuture#completed(Future|Stage))\(/
  @made_map ~r/^java\.util\.(Map#(of|entry)|Collections#singletonMap)\(/
  @passed ~r/^java\.util\.((List|Set|Map)#copyOf|Collections#(unmodifiable|synchronized)\w+)\(/

  # What takes an object out, hands on all of them, or gives the same object.
  @taken ~w(copy distinct dropWhile element entrySet exchange filter findAny findFirst firstEntry
            floorEntry ceilingEntry higherEntry lowerEntry lastEntry first last fork get getAcquire
            getAndAccumulate getAndSet getAndUpdate getFirst getLast getOpaque getPlain getRawResult
            getReference getValue invoke iterator join limit listIterator max min
            minimalCompletionStage next orTimeout orElseThrow parallel parallelStream peek peekFirst
            peekLast poll pollFirst pollFirstEntry pollLast pollLastEntry pop previous remove
            removeFirst removeLast resultNow sequential skip sorted stream take takeFirst takeLast
            takeWhile toCompletableFuture toList unordered values whenComplete whenCompleteAsync
            computeIfAbsent)
  @adds ~w(add addFirst addLast complete exchange getAndSet lazySet obtrudeValue offer offerFirst
           offerLast push put putFirst putIfAbsent putLast replace set setPlain setRelease setOpaque
           transfer tryTransfer)
  @swaps ~w(compareAndSet compareAndExchange weakCompareAndSet weakCompareAndSetPlain)
  # What gives a view that changes it, or changes it in a way that is not
  # followed.
  @views ~w(subList subMap headMap tailMap headSet tailSet subSet descendingMap descendingSet
            descendingKeySet setValue)
  # What gives the object that it is called on.
  @same ~w(completeAsync completeOnTimeout orTimeout toCompletableFuture fork)

  @doc "Whether an object of the class holds only what its constructor and calls put there."
  @spec created?(String.t()) :: boolean()
  def created?(class), do: class =~ @created

  @doc "Whether the call makes such an object that is empty."
  @spec empty?(String.t()) :: boolean()
  def empty?(key),
    do: String.starts_with?(key, "java.util.concurrent.ConcurrentHashMap#newKeySet(")

  @doc "Whether the call gives the object that it is made on."
  @spec same?(String.t()) :: boolean()
  def same?(key), do: key =~ @platform and name(key) in @same

  @doc """
  What the constructor puts there; `nil` if that is not known.

      iex> SdmapJavaArchive.Holders.first("java.util.ArrayList#<init>(Ljava/util/Collection;)V")
      [{:held, 0}]
  """
  @spec first(String.t()) :: [source()] | nil
  def first(key), do: first(class(key), types(key))

  defp first(_class, []), do: []
  defp first("java.util.concurrent.FutureTask", [_]), do: [{:returned, 0}]
  defp first("java.util.concurrent.FutureTask", [_, _]), do: [{:argument, 1}]

  defp first("java.util.concurrent." <> name, _types)
       when name in ~w(ExecutorCompletionService SubmissionPublisher),
       do: []

  # A size, or an order.
  defp first(_class, [type | _]) when type in ~w(int java.util.Comparator), do: []

  defp first("java.util.concurrent.atomic.Atomic" <> _, ["java.lang.Object" | _]),
    do: [{:argument, 0}]

  defp first(_class, _types), do: [{:held, 0}]

  @doc """
  Where the objects come from that the result of the call holds or is one
  of; `nil` if that is not known.

      iex> SdmapJavaArchive.Holders.result("java.util.concurrent.Future#get()Ljava/lang/Object;")
      [:element]
  """
  @spec result(String.t()) :: [source()] | nil
  def result(key) do
    cond do
      not (key =~ @platform) or key =~ ~r/\)([A-Z]|Ljava\/lang\/String;)$/ -> nil
      key =~ @made -> [:arguments]
      key =~ @made_map -> [:values]
      key =~ @passed -> [{:held, 0}]
      true -> result(name(key), types(key), class(key))
    end
  end

  defp result("requireNonNull", _types, "java.util.Objects"), do: [{:argument, 0}]

  defp result("requireNonNullElse", _types, "java.util.Objects"),
    do: [{:argument, 0}, {:argument, 1}]

  defp result("get", [], "java.util.function.Supplier"), do: [:called]
  defp result("call", [], "java.util.concurrent.Callable"), do: [:called]
  defp result("withInitial", _types, _class), do: [{:returned, 0}]
  defp result("supplyAsync", _types, _class), do: [{:returned, 0}]
  defp result("failedFuture", _types, _class), do: []
  defp result("anyOf", _types, _class), do: [:results]

  defp result("submit", types, _class) do
    case types do
      ["java.lang.Runnable"] -> []
      ["java.lang.Runnable", _] -> [{:argument, 1}]
      [_] -> [{:returned, 0}]
      _ -> nil
    end
  end

  defp result("schedule", ["java.util.concurrent.Callable" | _], _class), do: [{:returned, 0}]
  defp result("invoke", [_], _class), do: [{:returned, 0}]

  defp result(name, ["java.util.Collection" | _], _class) when name in ~w(invokeAll invokeAny),
    do: [{:each_returned, 0}]

  defp result(name, types, _class) when name in ~w(map flatMap thenApply thenCompose handle),
    do: if(types == [], do: nil, else: [{:returned, 0}])

  defp result(name, _types, _class)
       when name in ~w(thenApplyAsync thenComposeAsync handleAsync updateAndGet),
       do: [{:returned, 0}]

  defp result(name, _types, _class)
       when name in ~w(thenCombine thenCombineAsync applyToEither applyToEitherAsync
                       accumulateAndGet compute computeIfPresent search searchValues),
       do: [{:returned, 1}]

  defp result("merge", [_, _, _], _class), do: [{:argument, 1}, {:returned, 2}]
  defp result("reduceValues", [_, _], _class), do: [:element, {:returned, 1}]
  defp result("reduce", [_], _class), do: [:element, {:returned, 0}]
  defp result("reduce", [_, _], _class), do: [{:argument, 0}, {:returned, 1}]

  defp result(name, [_ | _], _class)
       when name in ~w(exceptionally exceptionallyAsync exceptionallyCompose
                       exceptionallyComposeAsync or orElseGet completeAsync),
       do: [:element, {:returned, 0}]

  defp result(name, _types, _class) when name in ~w(orElse getNow completeOnTimeout),
    do: [:element, {:argument, 0}]

  defp result("getOrDefault", _types, _class), do: [:element, {:argument, 1}]
  defp result(name, _types, _class) when name in @taken, do: [:element]
  defp result(_name, _types, _class), do: nil

  @doc """
  What the call puts into the object that it is made on: nothing for one
  that only reads; `nil` if that is not known.

      iex> SdmapJavaArchive.Holders.added("java.util.List#add(ILjava/lang/Object;)V")
      [{:argument, 1}]
  """
  @spec added(String.t()) :: [source()] | nil
  def added(key), do: added(name(key), types(key), class(key))

  defp added(name, _types, _class) when name in @views, do: nil

  defp added(name, types, "java.util.concurrent.atomic.Atomic" <> _ = class)
       when name in @swaps or name in @adds do
    paired? = class =~ ~r/(Stamped|Markable)Reference$/

    cond do
      not paired? -> [{:argument, length(types) - 1}]
      name in @swaps -> [{:argument, 1}]
      true -> [{:argument, 0}]
    end
  end

  defp added(name, types, _class) when name in ~w(updateAndGet getAndUpdate),
    do: [{:returned, length(types) - 1}]

  defp added(name, [_, _], _class) when name in ~w(accumulateAndGet getAndAccumulate),
    do: [{:returned, 1}]

  defp added(name, _types, _class) when name in ~w(accumulateAndGet getAndAccumulate), do: nil

  defp added("submit", _types, "java.util.concurrent.SubmissionPublisher"), do: [{:argument, 0}]
  defp added("offer", _types, "java.util.concurrent.SubmissionPublisher"), do: [{:argument, 0}]
  defp added("submit", _types, "java.util.concurrent." <> _ = _class), do: [{:returned, 0}]

  defp added(name, [_, "long", _], _class)
       when name in ~w(offer offerFirst offerLast tryTransfer exchange),
       do: [{:argument, 0}]

  defp added("completeAsync", _types, _class), do: [{:returned, 0}]
  defp added("completeOnTimeout", _types, _class), do: [{:argument, 0}]
  defp added("merge", _types, _class), do: [{:argument, 1}, {:returned, 2}]

  defp added(name, _types, _class) when name in ~w(compute computeIfAbsent computeIfPresent),
    do: [{:returned, 1}]

  defp added("replaceAll", _types, _class), do: [{:returned, 0}]

  defp added(name, types, _class) when name in ~w(addAll putAll),
    do: [{:held, length(types) - 1}]

  defp added(name, [_ | _] = types, _class) when name in @adds,
    do: [{:argument, length(types) - 1}]

  defp added(_name, _types, _class), do: []

  defp class(key), do: key |> String.split("#", parts: 2) |> hd()
  defp name(key), do: key |> String.split(["#", "("]) |> Enum.at(1)

  defp types(key) do
    with [_, rest] <- String.split(key, "(", parts: 2),
         {:ok, {types, _returns}} <- Descriptor.method("(" <> rest),
         do: types,
         else: (_ -> [])
  end
end
