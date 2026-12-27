require 'multicore'
require 'text'

job = Multicore.spawn(:sum_to, 1_000_000)
puts "words on the other core = #{Multicore.run(:words, 'one two  three')}"
puts "sum_to(1000000) = #{job.value}"
puts "sum_to(1000000) on the VM = #{Text.sum_to(1_000_000)}"

puts "upper('core') = #{Multicore.run(:upper, 'core').inspect}"
puts "upper of 70 bytes = #{Multicore.run(:upper, 'a' * 70).inspect}"
puts "mean(1.0, 2) = #{Multicore.run(:mean, 1.0, 2)}"
puts "blank(' ') = #{Multicore.run(:blank, ' ')}"

Multicore.run(:words, 'a')
puts "seen on the other core = #{Multicore.run(:seen)}, on the VM = #{Text.seen}"

Multicore.close
puts "running after close = #{Multicore.running?}"
