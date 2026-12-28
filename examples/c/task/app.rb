require 'multicore'

scan = Multicore.task(:scan).start
sleep_ms(5) while scan.running?
puts "after #{Multicore.run(:scans)} scans: #{scan.state}"
scan.stop
puts "the scan is #{scan.state}"
Multicore.close
