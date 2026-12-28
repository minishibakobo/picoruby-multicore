# Kernels that keep running: start / wake / stop, how one ends, and its turns with run.
class TasksTest < Picotest::Test
  def teardown
    Multicore.task(:tick).stop
    Multicore.close
  end

  def failure
    yield
    nil
  rescue => e
    e
  end

  def until_true
    i = 0
    while i < 200
      return true if yield
      sleep_ms(10)
      i += 1
    end
    false
  end

  def tick(mode)
    Multicore.run(:mode, mode)
    Multicore.task(:tick).start
  end

  def test_a_task_keeps_stepping_until_it_is_stopped
    task = tick(1)
    assert_equal :running, task.state
    assert task.running?
    assert until_true { Multicore.run(:ticks) > 5 }
    task.stop
    assert_equal :stopped, task.state
    ticks = Multicore.run(:ticks)
    sleep_ms(30)
    assert_equal ticks, Multicore.run(:ticks)
  end

  def test_a_task_that_waits_steps_at_a_wake
    task = tick(-1)
    assert until_true { Multicore.run(:ticks) == 1 }
    task.start
    sleep_ms(30)
    assert_equal 1, Multicore.run(:ticks)
    task.wake
    assert until_true { Multicore.run(:ticks) == 2 }
  end

  def test_a_task_that_ends_itself_can_start_again
    task = tick(-2)
    assert until_true { task.state == :ended }
    assert_nil task.error
    task.start
    assert until_true { task.state == :ended }
    assert_equal 2, Multicore.run(:ticks)
  end

  def test_a_step_that_raises_ends_the_task_and_keeps_the_message
    task = tick(-3)
    assert until_true { task.state == :raised }
    assert task.error.is_a?(Multicore::KernelError)
    assert_equal "tick: RuntimeError: bang", task.error.message
    Multicore.run(:mode, 1)
    task.start
    assert_equal :running, task.state
    assert_nil task.error
  end

  def test_a_task_and_the_jobs_take_turns
    tick(0)
    i = 0
    while i < 100
      Multicore.run(:mode, 0)
      i += 1
    end
    assert_equal 0, Multicore.run(:overlaps)
  end

  def test_a_task_outlives_close
    task = tick(1)
    Multicore.close
    assert task.running?
    assert Multicore.run(:ticks) >= 0
  end

  def test_stop_says_when_the_step_goes_on
    task = tick(-4)
    sleep_ms(20)
    e = failure { task.stop }
    assert e.is_a?(Multicore::Timeout)
    sleep_ms(600)
    task.stop
    assert_equal :stopped, task.state
  end

  def test_a_task_that_is_not_there
    assert failure { Multicore.task(:nothing) }.is_a?(Multicore::UnknownKernel)
    assert failure { Multicore.task(:add) }.is_a?(Multicore::NotATask)
    assert failure { Multicore.task(:odd).start }.is_a?(Multicore::Error)
    assert_equal :stopped, Multicore.task(:odd).state
    assert_equal 0, Multicore.task(:tick).stack_free
  end
end
