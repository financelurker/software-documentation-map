# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaArchive.Later do
  @moduledoc """
  Which objects of the JDK only keep the functions that they get, and what
  runs these: a `Thread` runs its code when it is started, a `FutureTask`
  when it is run, a `CyclicBarrier` when it is awaited, and the callbacks of
  a `CompletableFuture` when it completes.
  """

  alias SdmapJavaArchive.Descriptor

  @concurrent "java.util.concurrent."

  # The calls that never run the code, by the class of the object.
  @thread ~w(getId getName getPriority getState getThreadGroup interrupt isAlive isDaemon
             isInterrupted isVirtual join setDaemon setName setPriority
             setUncaughtExceptionHandler threadId)
  @still %{
    "java.lang.Thread" => @thread,
    "java.lang.ThreadLocal" => ~w(remove set),
    (@concurrent <> "FutureTask") => ~w(cancel isCancelled isDone state),
    (@concurrent <> "CyclicBarrier") => ~w(getNumberWaiting getParties isBroken reset),
    (@concurrent <> "atomic.LongAccumulator") => ~w(reset),
    (@concurrent <> "atomic.DoubleAccumulator") => ~w(reset)
  }

  # The calls that give such an object without its constructor.
  @makes %{
    (@concurrent <> "ThreadFactory#newThread") => "java.lang.Thread",
    "java.lang.Thread$Builder#unstarted" => "java.lang.Thread",
    "java.lang.Thread$Builder$OfPlatform#unstarted" => "java.lang.Thread",
    "java.lang.Thread$Builder$OfVirtual#unstarted" => "java.lang.Thread",
    "java.lang.ThreadLocal#withInitial" => "java.lang.ThreadLocal"
  }

  @future [@concurrent <> "CompletableFuture", @concurrent <> "CompletionStage"]
  @on_result ~r/^(then(Accept|Apply|Compose|Run|Combine|AcceptBoth)|runAfterBoth)(Async)?$/
  @on_error ~r/^exceptionally(Compose)?(Async)?$/
  # What does not complete a future: it reads it, or adds a callback.
  @reads ~w(copy get getNow getNumberOfDependents handle handleAsync isCancelled
            isCompletedExceptionally isDone join minimalCompletionStage state whenComplete
            whenCompleteAsync)
  # What completes it without a result.
  @fails ~w(cancel completeExceptionally)

  @doc """
  The class of the object that keeps the functions which the call gets, and
  runs none of them itself; `nil` for any other call.

      iex> SdmapJavaArchive.Later.keeper("java.lang.Thread#<init>(Ljava/lang/Runnable;)V")
      "java.lang.Thread"
      iex> SdmapJavaArchive.Later.keeper("java.lang.Thread#startVirtualThread(Ljava/lang/Runnable;)Ljava/lang/Thread;")
      nil
  """
  @spec keeper(String.t()) :: String.t() | nil
  def keeper(key) do
    [call | _] = String.split(key, "(", parts: 2)

    case String.split(call, "#") do
      [class, "<init>"] when is_map_key(@still, class) -> class
      _ -> @makes[call]
    end
  end

  @doc "Whether a call of the method `name` on the object runs none of what it keeps."
  @spec still?(String.t(), String.t()) :: boolean()
  def still?(keeper, name), do: name in Map.get(@still, keeper, [])

  @doc """
  When a call runs the callback that is its argument `n`: `:result` or
  `:error` once a future has a result or fails, `:rejected` if an executor
  does not take a task; `nil` for any other call.
  """
  @spec only_on(String.t(), non_neg_integer()) :: :result | :error | :rejected | nil
  def only_on(key, n) do
    [class, rest] = String.split(key, "#", parts: 2)
    [name, descriptor] = String.split(rest, "(", parts: 2)

    cond do
      class in @future and name =~ @on_result -> :result
      class in @future and name =~ @on_error -> :error
      class == @concurrent <> "ThreadPoolExecutor" and rejects?(descriptor, n) -> :rejected
      true -> nil
    end
  end

  defp rejects?(descriptor, n) do
    case Descriptor.method("(" <> descriptor) do
      {:ok, {types, _returns}} -> Enum.at(types, n) == @concurrent <> "RejectedExecutionHandler"
      :error -> false
    end
  end

  @doc "Whether the call makes a future that has no result yet, or never gets one."
  @spec open?(map()) :: boolean()
  def open?(%{"kind" => "create", "class" => "java.util.concurrent.CompletableFuture"}), do: true

  def open?(%{"method" => "java.util.concurrent.CompletableFuture#failed" <> _}), do: true
  def open?(_node), do: false

  @doc "Whether a call on a future never gives it a result."
  @spec resultless?(String.t()) :: boolean()
  def resultless?(key) do
    name = key |> String.split(["#", "("]) |> Enum.at(1)
    name in @reads or name in @fails or name =~ @on_result or name =~ @on_error
  end
end
