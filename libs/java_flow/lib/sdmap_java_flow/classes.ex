# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaFlow.Classes do
  @moduledoc """
  The classes of Java code and their methods, as the `jar` analyzer found
  them, with their super types.
  """

  alias SdmapSdk.Element

  @typedoc """
  The classes by name (`types`) and their methods, sorted by key, by the
  id of their class (`methods_of`). An analyzer's own index with these two
  keys will do.
  """
  @type t :: %{
          :types => %{String.t() => Element.t()},
          :methods_of => %{SdmapSpec.Id.t() => [Element.t()]},
          optional(atom()) => term()
        }

  @doc "Indexes the classes among `units`, of equal names the last, and the methods among `functions`."
  @spec index([Element.t()], [Element.t()]) :: t()
  def index(units, functions) do
    methods = Enum.group_by(functions, & &1.parent)

    %{
      types: Map.new(units, &{&1.key, &1}),
      methods_of: Map.new(methods, fn {id, ms} -> {id, Enum.sort_by(ms, & &1.key)} end)
    }
  end

  @doc """
  The class and its super types that `types` has, each once: the class, then its interfaces (each followed
  by its own super types), then its super class (followed by its own).
  Other types are left out, and so are their super types.
  """
  @spec hierarchy(t(), Element.t()) :: [Element.t()]
  def hierarchy(java, class) do
    {list, _seen} = visit(java, class, {[], %{}})
    Enum.reverse(list)
  end

  defp visit(java, class, {acc, seen}) do
    if Map.has_key?(seen, class.key) do
      {acc, seen}
    else
      parents =
        Map.get(class.attributes, "interfaces", []) ++ List.wrap(class.attributes["super"])

      parents
      |> Enum.map(&java.types[&1])
      |> Enum.reject(&is_nil/1)
      |> Enum.reduce({[class | acc], Map.put(seen, class.key, true)}, &visit(java, &1, &2))
    end
  end

  @doc "The method's name and descriptor, which identify it within its class hierarchy."
  @spec signature(Element.t()) :: String.t()
  def signature(method), do: method.key |> String.split("#", parts: 2) |> List.last()

  @doc "The methods of a class, sorted by key."
  @spec methods(t(), Element.t()) :: [Element.t()]
  def methods(java, class), do: Map.get(java.methods_of, class.id, [])

  @doc """
  The methods with code that a class inherits, each once, sorted by key:
  those of its super classes, nearest first, then the `default` methods of
  its interfaces, that neither the class nor a nearer one declares.
  """
  @spec inherited(t(), Element.t()) :: [Element.t()]
  def inherited(java, class) do
    {interfaces, classes} =
      java |> hierarchy(class) |> Enum.split_with(&(&1.attributes["kind"] == "interface"))

    own = for m <- methods(java, class), into: %{}, do: {signature(m), nil}

    for(c <- classes ++ interfaces, c.id != class.id, m <- methods(java, c), do: m)
    |> Enum.reduce(own, &Map.put_new(&2, signature(&1), &1))
    |> Map.values()
    |> Enum.filter(&(&1 != nil and inherits?(&1)))
    |> Enum.sort_by(& &1.key)
  end

  defp inherits?(%Element{attributes: a} = method) do
    not String.starts_with?(signature(method), "<") and
      Enum.all?(~w(abstract private static), &(&1 not in (a["access"] || [])))
  end

  @doc "The method with the key `Class#name(descriptor)`, or `nil` if the map has none."
  @spec method(t(), String.t()) :: Element.t() | nil
  def method(java, key) do
    with [class_key, _] <- String.split(key, "#", parts: 2),
         %Element{} = class <- java.types[class_key] do
      Enum.find(methods(java, class), &(&1.key == key))
    else
      _ -> nil
    end
  end

  @max_constructors 5

  @doc """
  The fields that a constructor stores its parameter `index` in as it is,
  sorted: its own (attribute `stores`), and those of the constructors that
  it hands the parameter on to with `this(…)` or `super(…)`, up to
  #{@max_constructors} of them.
  """
  @spec stored(t(), Element.t(), non_neg_integer()) :: [String.t()]
  def stored(java, constructor, index),
    do: java |> stored(constructor, index, @max_constructors) |> Enum.uniq() |> Enum.sort()

  defp stored(java, %Element{attributes: a}, index, left) do
    own = for %{"parameter" => ^index, "name" => name} <- a["stores"] || [], do: name

    handed =
      for %{"kind" => "call", "constructor" => true, "method" => key, "from" => from} <-
            (a["control_flow"] || %{})["nodes"] || [],
          left > 0,
          {%{"parameter" => ^index}, i} <- Enum.with_index(from),
          %Element{} = next <- [method(java, key)],
          name <- stored(java, next, i, left - 1),
          do: name

    own ++ handed
  end

  @doc "The methods further up that the method overrides or implements, which a call may name instead."
  @spec overridden(t(), Element.t()) :: [Element.t()]
  def overridden(java, method) do
    [class_key, signature] = String.split(method.key, "#", parts: 2)
    class = java.types[class_key]

    if class == nil or String.starts_with?(signature, "<init>") do
      []
    else
      for type <- tl(hierarchy(java, class)),
          m <- methods(java, type),
          signature(m) == signature,
          do: m
    end
  end

  @doc """
  The methods whose code a call of `method` runs: the method, or, of one
  without code (abstract, or of an interface), those that implement it in
  the classes below, sorted by class.
  """
  @spec bodies(t(), Element.t()) :: [Element.t()]
  def bodies(java, method) do
    [owner, signature] = String.split(method.key, "#", parts: 2)

    if match?(%{"control_flow" => %{"nodes" => [_ | _]}}, method.attributes) do
      [method]
    else
      for {_key, type} <- Enum.sort(java.types),
          Enum.any?(tl(hierarchy(java, type)), &(&1.key == owner)),
          m <- methods(java, type),
          signature(m) == signature,
          do: m
    end
  end
end
