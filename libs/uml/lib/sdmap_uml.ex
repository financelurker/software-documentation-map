# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapUml do
  @moduledoc """
  UML diagrams of a Software Documentation Map.

  The diagrams nest: a component diagram of each artifact, the package
  diagram of its code, a class diagram per package, the tables of its
  database, and so on (see `SdmapUml.Build`). The model is plain structs
  (`SdmapUml.Node`, `SdmapUml.Member`, `SdmapUml.Edge`); `SdmapUml.Layout` places
  it for drawing, and `SdmapUml.Mermaid` writes each diagram as Mermaid text.
  `SdmapUml.View` projects the map onto a view first, so that representing
  elements (such as Spring beans) stand for what they represent.
  `SdmapUml.Sequence` adds sequence diagrams of the map's entry points, built
  from its `calls` links.

  Everything here is a pure function of the elements and links it is
  given: the same map gives the same diagrams and the same text, whatever
  the order of its elements and links.
  """

  @doc "The nested UML diagrams of a map's elements and links. See `SdmapUml.Build.build/3`."
  @spec diagrams([SdmapSdk.Element.t()], [SdmapSdk.Link.t()]) :: [SdmapUml.Node.t()]
  defdelegate diagrams(elements, links), to: SdmapUml.Build, as: :build

  @doc """
  The nested UML diagrams of a view's elements and links, with the full
  map they were projected from (see `SdmapUml.view/3`), so that components
  show their contracts, public operations and lower levels. See
  `SdmapUml.Build.build/3`.
  """
  @spec diagrams(
          [SdmapSdk.Element.t()],
          [SdmapSdk.Link.t()],
          SdmapUml.Build.full()
        ) ::
          [SdmapUml.Node.t()]
  defdelegate diagrams(elements, links, full), to: SdmapUml.Build, as: :build

  @doc "The elements and links a view shows. See `SdmapUml.View.project/3`."
  @spec view([SdmapSdk.Element.t()], [SdmapSdk.Link.t()], SdmapUml.View.t()) ::
          {[SdmapSdk.Element.t()], [SdmapSdk.Link.t()]}
  defdelegate view(elements, links, view), to: SdmapUml.View, as: :project

  @doc "The nested layout of the diagrams. See `SdmapUml.Layout.layout/1`."
  @spec layout([SdmapUml.Node.t()]) :: SdmapUml.Layout.t()
  defdelegate layout(roots), to: SdmapUml.Layout

  @doc "The Mermaid text of every diagram. See `SdmapUml.Mermaid.diagrams/1`."
  @spec mermaid([SdmapUml.Node.t()]) :: [SdmapUml.Mermaid.diagram()]
  defdelegate mermaid(roots), to: SdmapUml.Mermaid, as: :diagrams

  @typedoc "The Mermaid text of the sequence diagram of one entry point."
  @type sequence :: %{
          node: String.t(),
          path: [String.t()],
          type: :sequence_diagram,
          text: String.t()
        }

  @doc """
  The Mermaid sequence diagram of every entry point of the map, `depth`
  levels of calls deep (see `SdmapUml.Sequence`), in the order of
  `SdmapUml.Sequence.entry_points/2`.

  `node` identifies the diagram (the entry element and its method), `path`
  is `["Sequences", <entry element's name>]`. `targets` is what the calls of
  the map run, if the caller has it.
  """
  @spec sequences(
          [SdmapSdk.Element.t()],
          [SdmapSdk.Link.t()],
          pos_integer(),
          SdmapReach.CallTargets.t() | nil
        ) :: [sequence()]
  def sequences(elements, links, depth, targets \\ nil) when is_integer(depth) and depth > 0 do
    by_id = Map.new(elements, &{&1.id, &1})
    calls = SdmapUml.Sequence.calls(links)
    crossings = SdmapUml.Sequence.crossings(elements, links)
    dispatches = SdmapUml.Sequence.dispatches(elements, links, targets)
    builders = SdmapUml.Prepare.builders(elements)
    aspects = SdmapUml.Sequence.aspects(elements, links, targets)

    for entry <- SdmapUml.Sequence.entry_points(elements, links) do
      %{
        node: "sequence/" <> entry.element.id <> "/" <> entry.method.id,
        path: ["Sequences", entry.element.name],
        type: :sequence_diagram,
        text:
          SdmapUml.Sequence.mermaid(
            entry,
            depth,
            by_id,
            calls,
            crossings,
            dispatches,
            builders,
            aspects
          )
      }
    end
  end
end
