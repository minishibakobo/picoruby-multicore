/* esp32: each task is a FreeRTOS task pinned to its core. An ended task suspends itself, and
 * MULTICORE_task_stop (or the next start) deletes it, since a task whose stack is in PSRAM cannot
 * free that itself. */
#include "freertos/FreeRTOS.h"
#include "freertos/idf_additions.h"
#include "freertos/semphr.h"
#include "freertos/task.h"
#include "esp_heap_caps.h"

#include "../../include/multicore.h"
#include "../../include/multicore_task.h"

#define GET(v)    __atomic_load_n(&(v), __ATOMIC_ACQUIRE)
#define SET(v, x) __atomic_store_n(&(v), (x), __ATOMIC_RELEASE)

static void
task_main(void *arg)
{
  multicore_task_t *task = arg;
  while (!GET(task->stopping)) {
    const int32_t wait = task->config.step(task->config.context);
    if (wait <= MULTICORE_TASK_END) break;
    if (wait == 0 || GET(task->stopping)) continue;
    ulTaskNotifyTake(pdTRUE, wait == MULTICORE_TASK_UNTIL_WOKEN ? portMAX_DELAY : (TickType_t)(wait / portTICK_PERIOD_MS) + 1);
  }
  SET(task->alive, 0);
  for (;;) vTaskSuspend(NULL);
}

static void
reap(multicore_task_t *task)
{
  while (eTaskGetState(task->handle) != eSuspended) vTaskDelay(1);
  if (task->config.stack_in_psram) vTaskDeleteWithCaps(task->handle);
  else vTaskDelete(task->handle);
  task->handle = NULL;
}

int
MULTICORE_task_start(multicore_task_t *task, const multicore_task_config_t *config)
{
  if (task->handle != NULL) {
    if (GET(task->alive)) return MULTICORE_OK;
    reap(task);
  }
  if (config->core < 0 || config->core >= portNUM_PROCESSORS || config->priority < 1 ||
      tskIDLE_PRIORITY + config->priority >= configMAX_PRIORITIES) {
    return MULTICORE_START_FAILED;
  }
  task->config = *config;
  SET(task->stopping, 0);
  SET(task->alive, 1);
  TaskHandle_t *handle = (TaskHandle_t *)&task->handle;
  const UBaseType_t priority = tskIDLE_PRIORITY + config->priority;
  const BaseType_t made = config->stack_in_psram
    ? xTaskCreatePinnedToCoreWithCaps(task_main, config->name, config->stack_bytes, task, priority, handle, config->core,
                                      MALLOC_CAP_SPIRAM | MALLOC_CAP_8BIT)
    : xTaskCreatePinnedToCore(task_main, config->name, config->stack_bytes, task, priority, handle, config->core);
  if (made == pdPASS) return MULTICORE_OK;
  task->handle = NULL;
  SET(task->alive, 0);
  return MULTICORE_NO_MEMORY;
}

void
MULTICORE_task_wake(multicore_task_t *task)
{
  if (task->handle != NULL) xTaskNotifyGive((TaskHandle_t)task->handle);
}

bool
MULTICORE_task_wake_from_isr(multicore_task_t *task)
{
  BaseType_t woken = pdFALSE;
  if (task->handle != NULL) vTaskNotifyGiveFromISR(task->handle, &woken);
  return woken == pdTRUE;
}

bool
MULTICORE_task_stop(multicore_task_t *task, uint32_t timeout_ms)
{
  if (task->handle == NULL) return true;
  SET(task->stopping, 1);
  xTaskNotifyGive((TaskHandle_t)task->handle);
  const TickType_t from = xTaskGetTickCount();
  while (GET(task->alive)) {
    if (xTaskGetTickCount() - from > timeout_ms / portTICK_PERIOD_MS) return false;
    vTaskDelay(1);
  }
  reap(task);
  return true;
}

bool
MULTICORE_task_alive(multicore_task_t *task)
{
  return GET(task->alive);
}

int
MULTICORE_task_stack_free(multicore_task_t *task)
{
  return task->handle == NULL ? 0 : (int)uxTaskGetStackHighWaterMark(task->handle);
}

_Static_assert(sizeof(StaticSemaphore_t) <= sizeof(((multicore_lock_t *)0)->memory), "a lock of multicore_task.h is too small");

/* The first user makes the lock, and any other waits for that: 0 not made, 1 being made, 2 made. */
void
MULTICORE_lock(multicore_lock_t *lock)
{
  if (GET(lock->made) != 2) {
    int32_t nobody = 0;
    if (__atomic_compare_exchange_n(&lock->made, &nobody, 1, false, __ATOMIC_ACQ_REL, __ATOMIC_ACQUIRE)) {
      xSemaphoreCreateMutexStatic((StaticSemaphore_t *)lock->memory);
      SET(lock->made, 2);
    }
    while (GET(lock->made) != 2) vTaskDelay(1);
  }
  xSemaphoreTake((SemaphoreHandle_t)lock->memory, portMAX_DELAY);
}

void
MULTICORE_unlock(multicore_lock_t *lock)
{
  xSemaphoreGive((SemaphoreHandle_t)lock->memory);
}
