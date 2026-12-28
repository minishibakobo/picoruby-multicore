require 'multicore'
require 'calc'

short = Multicore.spawn(:fib, 30)
long = Multicore.spawn(:fib, 40)
puts "fib(40) = #{long.value}"
puts "fib(30) = #{short.value}"
puts "fib(30) on the VM = #{Calc.fib(30)}"

puts "half(5.0) = #{Multicore.run(:half, 5.0)}"
puts "greet(\"core\") = #{Multicore.run(:greet, 'core').inspect}"
puts "div(7, 2) = #{Multicore.run(:div, 7, 2)}"

begin
  Multicore.run(:div, 7, 0)
rescue Multicore::KernelError => e
  puts "div(7, 0) raised Multicore::KernelError: #{e.message}"
end

beat = Multicore.task(:tick).start
puts "the beat is #{beat.state}"
sleep_ms(5) while Multicore.run(:beats) < 3
puts "beats counted: #{Multicore.run(:beats) >= 3}"
sleep_ms(5) while beat.running?
puts "after #{Multicore.run(:beats)} beats: #{beat.state}, #{beat.error.message}"
beat.stop
puts "the beat is #{beat.state}"

Multicore.close
puts "running after close = #{Multicore.running?}"
