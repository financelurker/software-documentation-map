# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCore.Query.Chain do
  @moduledoc """
  The steps of a chain, depth first, as `SdmapCore.Query.chain/4` gives
  them without the option `abstract`, for the index
  (`SdmapCore.Query`) and for a list of elements
  (`SdmapCore.Query.Scan`).

  Code that intercepts a step and goes on to it is there twice if it does
  something afterwards: before the step with what it does until then, and
  behind the step, marked `resumed`, with the rest.
  """

  alias SdmapCore.Query.Aspects
  alias SdmapSdk.{Element, Link}

  @typedoc """
  How the chain reads the map: `out` what an element does in an
  application (`t:SdmapCore.Query.Aspects.out/0`), `behind` the
  application the chain is in where a link of an element leads to another,
  and `ends?` whether a contract ends it.
  """
  @type access :: %{
          out: (Element.t(), SdmapReach.home() -> Aspects.out()),
          behind: (Element.t(), Link.t(), Element.t(), SdmapReach.home() -> SdmapReach.home()),
          ends?: (Element.t() -> boolean())
        }

  @doc "The steps from `start` in the application `home`, at most `max` deep."
  @spec steps(Element.t(), SdmapReach.home(), access(), pos_integer()) ::
          [SdmapCore.Query.step()]
  def steps(start, home, access, max) do
    at = %{element: start, home: home, depth: 1, max: max, access: access}
    {steps, rest, expanded} = expand(at, MapSet.new([{home, start.id}]))
    {behind, _expanded} = resume(rest, expanded)
    steps ++ behind
  end

  # The steps below an element up to where it goes on to what it
  # intercepts, what is left behind that (for `resume/2`), and the elements
  # expanded so far, each with the application.
  defp expand(%{depth: depth, max: max}, expanded) when depth > max, do: {[], nil, expanded}

  defp expand(at, expanded) do
    trees =
      Enum.flat_map(at.access.out.(at.element, at.home), fn
        :proceed -> [:proceed]
        {_link, trees} -> trees
      end)

    walk(trees, at, [], expanded)
  end

  defp walk([], _at, done, expanded), do: {joined(done), nil, expanded}

  defp walk([:proceed | trees], at, done, expanded),
    do: {joined(done), %{trees: trees, at: at, within: nil}, expanded}

  defp walk([{_, _, _, :proceed} = tree | trees], at, done, expanded) do
    {step, below, rest, expanded} = step(tree, at, expanded)
    within = if rest, do: {step, rest}
    {joined([[step | below] | done]), %{trees: trees, at: at, within: within}, expanded}
  end

  defp walk([{_, _, _, inner} = tree | trees], at, done, expanded) do
    {step, below, rest, expanded} = step(tree, at, expanded)
    {inside, nil, expanded} = walk(inner, at, [], expanded)
    {behind, expanded} = resumed({step, rest}, expanded)
    walk(trees, at, [behind, inside, [step | below] | done], expanded)
  end

  defp joined(done), do: done |> Enum.reverse() |> Enum.concat()

  # What code does behind the place where it goes on.
  defp resume(nil, expanded), do: {[], expanded}

  defp resume(%{trees: trees, at: at, within: within}, expanded) do
    {inside, expanded} = resumed(within, expanded)
    {steps, nil, expanded} = walk(trees, at, [], expanded)
    {inside ++ steps, expanded}
  end

  defp resumed(nil, expanded), do: {[], expanded}

  defp resumed({step, rest}, expanded) do
    case resume(rest, expanded) do
      {[], expanded} -> {[], expanded}
      {steps, expanded} -> {[%{step | resumed: true} | steps], expanded}
    end
  end

  defp step({link, target, dispatch, _inner}, at, expanded) do
    ends = SdmapSpec.Contract.concept(target.type) != nil and at.access.ends?.(target)
    home = at.access.behind.(at.element, link, target, at.home)
    never = Aspects.runs(link) == :never
    seen = not never and MapSet.member?(expanded, {home, target.id})

    step = %{
      depth: at.depth,
      link: link,
      via: at.element,
      element: target,
      seen: seen,
      ends: ends,
      dispatch: dispatch,
      resumed: false
    }

    if seen or ends or never do
      {step, [], nil, expanded}
    else
      below = %{at | element: target, home: home, depth: at.depth + 1}
      {steps, rest, expanded} = expand(below, MapSet.put(expanded, {home, target.id}))
      {step, steps, rest, expanded}
    end
  end
end
