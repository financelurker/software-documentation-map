# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaArchive.Hooks do
  @moduledoc """
  Which methods the JDK runs on an object of a class that extends or
  implements one of its types, by the call that leads there:
  `pool.execute(task)` runs the `beforeExecute` of an own
  `ThreadPoolExecutor`, and `task.fork()` the `compute` of a
  `RecursiveAction`.
  """

  @concurrent "java.util.concurrent."

  @task %{
    ~w(fork invoke quietlyInvoke) => {~w(compute exec), []},
    ~w(get join quietlyJoin) => {[], ~w(compute exec)},
    ~w(cancel getRawResult isCancelled isCompletedAbnormally isCompletedNormally isDone) =>
      {[], []}
  }
  @submits ~w(invokeAll invokeAny submit)
  @pool %{
    ~w(execute) => {~w(afterExecute beforeExecute), []},
    @submits => {~w(afterExecute beforeExecute execute newTaskFor), []},
    ~w(close shutdown shutdownNow) => {[], ~w(terminated)},
    ~w(awaitTermination getActiveCount getPoolSize getQueue isShutdown isTerminated) => {[], []}
  }
  @synchronizer %{
    ~w(acquire acquireInterruptibly tryAcquireNanos) => {~w(tryAcquire), []},
    ~w(acquireShared acquireSharedInterruptibly tryAcquireSharedNanos) =>
      {~w(tryAcquireShared), []},
    ~w(release) => {~w(tryRelease), []},
    ~w(releaseShared) => {~w(tryReleaseShared), []}
  }

  # By the type that the class extends and the names of the calls: the
  # methods that each call runs, and those that it may run.
  @types %{
    "java.lang.Thread" => %{
      ~w(run start) => {~w(run), []},
      ~w(getName interrupt isAlive isDaemon isInterrupted join setDaemon setName setPriority) =>
        {[], []}
    },
    "java.lang.ThreadLocal" => %{
      ~w(get) => {[], ~w(initialValue)},
      ~w(remove set) => {[], []}
    },
    "java.util.TimerTask" => %{
      ~w(run) => {~w(run), []},
      ~w(cancel scheduledExecutionTime) => {[], []}
    },
    (@concurrent <> "AbstractExecutorService") => %{@submits => {~w(execute newTaskFor), []}},
    (@concurrent <> "ThreadPoolExecutor") => @pool,
    (@concurrent <> "ForkJoinTask") => @task,
    (@concurrent <> "RecursiveAction") => @task,
    (@concurrent <> "RecursiveTask") => @task,
    (@concurrent <> "FutureTask") => %{
      ~w(run) => {~w(done set), ~w(setException)},
      ~w(cancel) => {[], ~w(done)},
      ~w(get isCancelled isDone) => {[], []}
    },
    (@concurrent <> "Phaser") => %{
      ~w(arrive arriveAndAwaitAdvance arriveAndDeregister) => {[], ~w(onAdvance)}
    },
    (@concurrent <> "locks.AbstractQueuedSynchronizer") => @synchronizer,
    (@concurrent <> "locks.AbstractQueuedLongSynchronizer") => @synchronizer
  }
  @calls for {type, calls} <- @types,
             {names, runs} <- calls,
             name <- names,
             into: %{},
             do: {{type, name}, runs}

  # The calls that run each task that they get.
  @runners for {class, names} <- %{
                 "java.util.Timer" => ~w(schedule scheduleAtFixedRate),
                 (@concurrent <> "CompletableFuture") => ~w(runAsync supplyAsync),
                 (@concurrent <> "Executor") => ~w(execute),
                 (@concurrent <> "ExecutorService") => ~w(execute invokeAll submit),
                 (@concurrent <> "ForkJoinPool") => ~w(execute invoke submit),
                 (@concurrent <> "ForkJoinTask") => ~w(invokeAll),
                 (@concurrent <> "ScheduledExecutorService") =>
                   ~w(execute schedule scheduleAtFixedRate scheduleWithFixedDelay submit),
                 (@concurrent <> "ThreadPoolExecutor") => ~w(execute submit)
               },
               name <- names,
               into: MapSet.new(),
               do: {class, name}
  @tasks ~w(call compute exec get run)

  @doc """
  The names of the methods that a call of the method `name` runs on an
  object of a class that extends `type`, and of those that it may run; `nil`
  if that is not known.

      iex> SdmapJavaArchive.Hooks.runs("java.util.concurrent.FutureTask", "run")
      {["done", "set"], ["setException"]}
      iex> SdmapJavaArchive.Hooks.runs("java.lang.Thread", "getId")
      nil
  """
  @spec runs(String.t() | nil, String.t()) :: {[String.t()], [String.t()]} | nil
  def runs(type, name), do: @calls[{type, name}]

  @doc """
  Whether a call of the method `name` of `class` runs each task that it gets.

      iex> SdmapJavaArchive.Hooks.runner?("java.util.concurrent.Executor", "execute")
      true
  """
  @spec runner?(String.t(), String.t()) :: boolean()
  def runner?(class, name), do: {class, name} in @runners

  @doc """
  Whether a call of the method `name` on an object of `class` runs the task
  that the object got when it was made.

      iex> SdmapJavaArchive.Hooks.starts?("java.lang.Thread", "start")
      true
  """
  @spec starts?(String.t(), String.t()) :: boolean()
  def starts?("java.lang.Thread", name), do: name in ~w(run start)
  def starts?(@concurrent <> "FutureTask", name), do: name == "run"
  def starts?(_class, _name), do: false

  @doc "The names of the methods that are the code of a task."
  @spec tasks() :: [String.t()]
  def tasks, do: @tasks
end
