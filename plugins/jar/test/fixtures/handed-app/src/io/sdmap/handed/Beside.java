// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package io.sdmap.handed;

import java.util.ArrayList;
import java.util.List;
import java.util.concurrent.CompletableFuture;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.Executor;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Future;
import java.util.concurrent.FutureTask;

/** Code that a method starts beside itself, and where it waits for it. */
class Beside {
  private final ExecutorService pool;
  private final Store store;

  Beside(ExecutorService pool, Store store) {
    this.pool = pool;
    this.store = store;
  }

  /** Runs its tasks in the calling thread. */
  static class InPlace implements Executor {
    @Override
    public void execute(Runnable task) {
      task.run();
    }
  }

  static class Job extends Thread {
    @Override
    public void run() {
      Beside.note();
    }
  }

  static void note() {}

  static int count() {
    return 1;
  }

  void forgets() {
    pool.execute(() -> note());
    count();
  }

  void waits() throws Exception {
    Future<Integer> f = pool.submit(() -> count());
    note();
    f.get();
  }

  void thread() throws Exception {
    Thread t = new Thread(() -> note());
    count();
    t.start();
    t.join();
  }

  void own() throws Exception {
    Job job = new Job();
    count();
    job.start();
    job.join();
  }

  void task() throws Exception {
    FutureTask<Integer> task = new FutureTask<>(() -> count());
    new Thread(task).start();
    task.get();
  }

  void chain() {
    CompletableFuture.supplyAsync(() -> count()).thenAccept(n -> note()).join();
  }

  void both() {
    CompletableFuture<Void> a = CompletableFuture.runAsync(() -> note());
    CompletableFuture<Integer> b = CompletableFuture.supplyAsync(() -> count());
    CompletableFuture.allOf(a, b).join();
  }

  void tasks() throws Exception {
    pool.invokeAll(List.of(() -> count(), () -> count()));
  }

  void loop(List<String> names) throws Exception {
    List<Future<Integer>> all = new ArrayList<>();
    for (String name : names) {
      all.add(pool.submit(() -> count()));
    }
    for (Future<Integer> f : all) {
      f.get();
    }
  }

  void streams(List<String> names) {
    List<CompletableFuture<Integer>> all =
        names.stream().map(n -> CompletableFuture.supplyAsync(() -> count())).toList();
    all.stream().map(CompletableFuture::join).toList();
  }

  void several(List<String> names) {
    names.parallelStream().forEach(n -> note());
  }

  void latch() throws Exception {
    CountDownLatch done = new CountDownLatch(1);
    pool.execute(() -> done.countDown());
    done.await();
  }

  void closes(ExecutorService own) throws Exception {
    own.submit(() -> count());
    own.awaitTermination(1, java.util.concurrent.TimeUnit.SECONDS);
  }

  CompletableFuture<Integer> load() {
    return CompletableFuture.supplyAsync(() -> count());
  }

  void helper() {
    CompletableFuture<Integer> f = load();
    note();
    f.join();
  }

  void inPlace() {
    Executor direct = Runnable::run;
    direct.execute(() -> note());
    new InPlace().execute(() -> note());
    CompletableFuture.runAsync(() -> note(), direct).join();
  }
}
