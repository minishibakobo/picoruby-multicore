#ifndef PICORUBY_MULTICORE_TASK_H_
#define PICORUBY_MULTICORE_TASK_H_

#include <stdbool.h>
#include <stdint.h>

/* Tasks that keep running on a core, and a lock, for C. ports/<board>/multicore_task.c holds
 * them, on esp32 (FreeRTOS) and posix (pthread); the rp2040 port has neither.
 *
 * A task calls `step` again and again. What it returns says when the next call is:
 *   0 at once, n > 0 after n milliseconds or at a wake, MULTICORE_TASK_UNTIL_WOKEN at a wake,
 *   MULTICORE_TASK_END never.
 * A wake during a step is kept for the wait after it. A task whose steps always return 0 keeps
 * every task of a lower priority on its core from running. */
typedef int32_t (*multicore_step_fn)(void *context);

#define MULTICORE_TASK_UNTIL_WOKEN (-1)
#define MULTICORE_TASK_END         (-2)

typedef struct {
  const char *name;
  multicore_step_fn step;
  void *context;
  int core;             /* esp32: 0 or 1. posix ignores it, priority and the two of the stack */
  int priority;         /* from 1; the higher runs first */
  uint32_t stack_bytes;
  bool stack_in_psram;  /* such a task must not write to flash */
} multicore_task_config_t;

/* The caller owns the memory: static, or alive until MULTICORE_task_stop has returned true. Zeroed at first. */
typedef struct {
  multicore_task_config_t config;
  void *handle;
  int32_t alive;
  int32_t stopping;
} multicore_task_t;

/* Starts the task, whose first step comes at once. A start and a stop come from the VM's core
 * (posix: its thread), where the port may allocate. MULTICORE_OK also when it is running already,
 * MULTICORE_START_FAILED for a core or a priority the board lacks, or MULTICORE_NO_MEMORY. */
int MULTICORE_task_start(multicore_task_t *task, const multicore_task_config_t *config);

void MULTICORE_task_wake(multicore_task_t *task);

/* The same from an interrupt. True when the interrupt should end with a switch to the task. */
bool MULTICORE_task_wake_from_isr(multicore_task_t *task);

/* Ends the task after its step and frees its memory. False when the step is still running after
 * `timeout_ms`; the task ends after that step, and another stop frees it. Not from the task itself. */
bool MULTICORE_task_stop(multicore_task_t *task, uint32_t timeout_ms);

/* False once the task has ended, by itself or by a stop. */
bool MULTICORE_task_alive(multicore_task_t *task);

/* The least stack that was ever left, in bytes; 0 when the task has not started, and on posix. */
int MULTICORE_task_stack_free(multicore_task_t *task);

/* A lock between tasks on both cores; zeroed memory is an open one, and it never allocates. Not
 * recursive, not for an interrupt. The one who holds it runs at the priority of the highest who
 * waits (esp32). */
typedef struct {
  uintptr_t memory[24];
  int32_t made;
} multicore_lock_t;

void MULTICORE_lock(multicore_lock_t *lock);
void MULTICORE_unlock(multicore_lock_t *lock);

#endif /* PICORUBY_MULTICORE_TASK_H_ */
