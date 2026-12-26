// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.handed;

import java.util.ArrayList;
import java.util.List;
import java.util.concurrent.CompletableFuture;
import java.util.concurrent.CyclicBarrier;
import java.util.concurrent.Executor;
import java.util.concurrent.ForkJoinTask;
import java.util.concurrent.FutureTask;
import java.util.concurrent.LinkedBlockingQueue;
import java.util.concurrent.RecursiveAction;
import java.util.concurrent.ThreadPoolExecutor;
import java.util.concurrent.TimeUnit;

/** Gives lambdas to objects of the JDK that run them later, if at all. */
class Later {
  static class Dropping implements Executor {
    public void execute(Runnable task) {}
  }

  static class Job extends RecursiveAction {
    protected void compute() {}
  }

  private final CyclicBarrier barrier = new CyclicBarrier(1, this::work);

  void work() {}

  void started() {
    Thread first = new Thread(() -> work());
    Thread second = new Thread(() -> work());
    second.setDaemon(true);
    second.start();
    first.isAlive();
  }

  void ran() {
    FutureTask<?> task = new FutureTask<>(() -> work(), null);
    task.run();
  }

  void cancelledTask() {
    new FutureTask<>(() -> work(), null).cancel(true);
  }

  Thread returned() {
    return new Thread(() -> work());
  }

  void listed(List<Thread> all) {
    all.add(new Thread(() -> work()));
  }

  void queued() throws InterruptedException {
    LinkedBlockingQueue<Runnable> first = new LinkedBlockingQueue<>();
    LinkedBlockingQueue<Runnable> second = new LinkedBlockingQueue<>();
    first.put(() -> work());
    second.put(() -> work());
    second.take().run();
    first.size();
  }

  void handedOn(Executor executor) {
    List<Runnable> tasks = new ArrayList<>();
    tasks.add(() -> work());
    tasks.forEach(executor::execute);
  }

  void open() {
    CompletableFuture<String> future = new CompletableFuture<>();
    future.thenApply(text -> text + "a").thenAccept(text -> work());
    future.isDone();
  }

  void failed() {
    CompletableFuture<String> future = new CompletableFuture<>();
    future.thenRun(() -> work());
    future.exceptionally(e -> "a");
    future.completeExceptionally(new IllegalStateException());
  }

  void completed() {
    CompletableFuture<String> future = new CompletableFuture<>();
    future.thenRun(() -> work());
    future.complete("a");
  }

  void completedElsewhere(List<CompletableFuture<String>> all) {
    CompletableFuture<String> future = new CompletableFuture<>();
    future.thenRun(() -> work());
    all.add(future);
  }

  private CompletableFuture<String> pending() {
    return new CompletableFuture<>();
  }

  void openFromMethod() {
    pending().thenRun(() -> work());
  }

  void recovered(CompletableFuture<String> future) {
    future.thenRun(() -> work()).exceptionally(e -> null);
  }

  void rejected(Executor executor) {
    ThreadPoolExecutor pool =
        new ThreadPoolExecutor(
            1, 1, 1, TimeUnit.SECONDS, new LinkedBlockingQueue<>(), (task, by) -> work());
    pool.execute(() -> work());
  }

  void dropped() {
    Executor executor = new Dropping();
    executor.execute(() -> work());
    CompletableFuture.runAsync(() -> work(), executor);
    CompletableFuture.runAsync(() -> work(), task -> {});
  }

  void awaited() throws Exception {
    barrier.await();
  }

  void forked() {
    fork(new Job());
  }

  private void fork(ForkJoinTask<?> task) {
    task.fork();
  }
}
