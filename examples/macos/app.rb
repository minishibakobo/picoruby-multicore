require 'multicore'
require 'ocr'

job = Multicore.spawn(:text, 'sample.png')
turns = 0
turns += 1 until job.done?
text = job.value

puts "read rb-vision-mac: #{text.include?('rb-vision-mac')}"
puts "read Japanese: #{text.include?('要件')}"
puts "the VM ran while it read: #{turns > 100}"
puts "the VM's own copy reads the same: #{Ocr.text('sample.png') == text}"
puts "a missing file: #{Multicore.run(:text, 'missing.png').inspect}"

Multicore.close
puts "running after close = #{Multicore.running?}"
