# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaArchive.Given do
  @moduledoc """
  What the methods of the JDK give to the functions that they get: in
  `first.thenCombine(second, (a, b) -> …)`, `a` is what `first` holds and
  `b` what `second` holds.

  A parameter of a function is given as

    * `:element`: what the object holds that the method is called on;
    * `{:held, n}`: what the argument `n` holds;
    * `{:argument, n}`: the argument `n` itself;
    * `{:returned, n}`: what the function that is argument `n` returned;
    * a list: one of these;
    * `nil`: something else, such as the key of a map or an exception.
  """

  alias SdmapJavaArchive.Descriptor

  @type source ::
          :element
          | {:held | :argument | :returned, non_neg_integer()}
          | [source()]
          | nil

  @future ~w(java.util.concurrent.CompletableFuture java.util.concurrent.CompletionStage)
  @atomic ~w(java.util.concurrent.atomic.AtomicReference)
  @ordering "java.util.Comparator"
  # Methods of streams, collections and `Optional` whose only function gets
  # each element.
  @each ~w(allMatch anyMatch dropWhile filter flatMap flatMapToDouble flatMapToInt flatMapToLong
           forEach forEachOrdered ifPresent ifPresentOrElse map mapToDouble mapToInt mapToLong
           noneMatch peek removeIf replaceAll takeWhile)
  @compares ~w(max min sort sorted)

  @doc """
  What each function among the arguments of the method gets, by the number
  of the argument, as far as it is known; `nil` if the method is not known.

      iex> SdmapJavaArchive.Given.to("java.util.Map#forEach(Ljava/util/function/BiConsumer;)V")
      %{0 => [nil, :element]}
  """
  @spec to(String.t()) :: %{non_neg_integer() => [source()]} | nil
  def to("java.util." <> _ = key) do
    with [class, rest] <- String.split(key, "#", parts: 2),
         [name, descriptor] <- String.split(rest, "(", parts: 2),
         {:ok, {types, _returns}} <- Descriptor.method("(" <> descriptor) do
      cond do
        class in @future -> name |> String.replace_suffix("Async", "") |> future()
        class in @atomic -> atomic(name)
        class == "java.util.Collections" -> sorting(name, types)
        class =~ ~r/Map$/ and match?(["long" | _], types) -> parallel(name, tl(types))
        class =~ ~r/Map$/ -> map(name)
        true -> elements(name, types)
      end
    else
      _ -> nil
    end
  end

  def to("java.lang.Iterable#forEach(" <> _), do: %{0 => [:element]}
  def to(_key), do: nil

  defp future(name) when name in ~w(thenApply thenAccept thenCompose), do: %{0 => [:element]}

  defp future(name) when name in ~w(thenCombine thenAcceptBoth),
    do: %{1 => [:element, {:held, 0}]}

  defp future(name) when name in ~w(applyToEither acceptEither),
    do: %{1 => [[:element, {:held, 0}]]}

  defp future(name) when name in ~w(handle whenComplete), do: %{0 => [:element, nil]}
  defp future(name) when name in ~w(exceptionally exceptionallyCompose), do: %{0 => [nil]}
  defp future(_name), do: nil

  defp atomic(name) when name in ~w(updateAndGet getAndUpdate), do: %{0 => [:element]}

  defp atomic(name) when name in ~w(accumulateAndGet getAndAccumulate),
    do: %{1 => [:element, {:argument, 0}]}

  defp atomic(_name), do: nil

  defp map(name) when name in ~w(forEach replaceAll compute),
    do: %{0 => [nil, :element], 1 => [nil, :element]}

  defp map("computeIfPresent"), do: %{1 => [nil, :element]}
  defp map("computeIfAbsent"), do: %{1 => [nil]}
  defp map("merge"), do: %{2 => [[:element, {:returned, 2}], {:argument, 1}]}
  defp map(_name), do: nil

  # `ConcurrentHashMap.forEach(threshold, …)` and the like.
  defp parallel(name, [_]) when name in ~w(forEach search), do: %{1 => [nil, :element]}
  defp parallel("forEach", [_, _]), do: %{1 => [nil, :element], 2 => [{:returned, 1}]}
  defp parallel(name, [_]) when name in ~w(forEachValue searchValues), do: %{1 => [:element]}
  defp parallel("forEachValue", [_, _]), do: %{1 => [:element], 2 => [{:returned, 1}]}
  defp parallel("reduceValues", [_]), do: %{1 => List.duplicate([:element, {:returned, 1}], 2)}
  defp parallel(name, _types), do: if(name =~ ~r/^(forEach|search|reduce)/, do: %{})

  defp sorting(name, [_, @ordering]) when name in @compares, do: %{1 => [{:held, 0}, {:held, 0}]}
  defp sorting(_name, _types), do: nil

  defp elements(name, [_ | _]) when name in @each, do: %{0 => [:element]}
  defp elements(name, [@ordering]) when name in @compares, do: %{0 => [:element, :element]}
  defp elements("mapMulti", _types), do: %{0 => [:element, nil]}

  defp elements("reduce", [_]), do: %{0 => [[:element, {:returned, 0}], :element]}

  defp elements("reduce", [_, _ | _]) do
    whole = [{:argument, 0}, {:returned, 1}]
    %{1 => [whole, :element], 2 => [whole ++ [{:returned, 2}], whole ++ [{:returned, 2}]]}
  end

  defp elements("iterate", [_, _]), do: %{1 => [[{:argument, 0}, {:returned, 1}]]}

  defp elements("iterate", [_, _, _]) do
    all = [[{:argument, 0}, {:returned, 2}]]
    %{1 => all, 2 => all}
  end

  defp elements("collect", [_, _, _]) do
    %{1 => [{:returned, 0}, :element], 2 => [{:returned, 0}, {:returned, 0}]}
  end

  defp elements(_name, _types), do: nil
end
