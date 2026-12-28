def check(*names)
  sh RbConfig.ruby, "#{__dir__}/test/run.rb", *names
end

VMS = %w[mruby mrubyc]
HOST = %w[test:picoruby test:picoruby-int32 test:femtoruby test:c test:spinel test:mixed:mruby test:mixed:mrubyc]
# Only this runs a 32-bit x86 program without a container
HOST << 'test:picoruby32' if RUBY_PLATFORM.start_with?('x86_64-linux')

task default: %w[lint test]

desc "Run the tests that this machine can run: #{HOST.join(' ')}"
task(:test) { check(*HOST) }

desc "Check the code that CRuby runs with RuboCop's Lint"
task :lint do
  sh 'bundle', 'exec', 'rubocop'
end

namespace :test do
  %w[picoruby picoruby-int32 femtoruby picoruby32].each do |config|
    desc "Run the tests on PicoRuby built with test/build_config/#{config}.rb"
    task(config) { check "test:#{config}" }
  end

  desc 'Run test/c/engine_test.c under ThreadSanitizer and AddressSanitizer'
  task(:c) { check 'test:c' }

  desc 'Call the kernel table spinel/kernel.rb writes over a spinel kernel from test/spinel/host.c'
  task(:spinel) { check 'test:spinel' }

  desc 'Run the apps of examples/c and examples/spinel on one table of C and spinel kernels, on both VMs'
  task(:mixed) { check(*VMS.map { |vm| "test:mixed:#{vm}" }) }

  VMS.each do |vm|
    desc "Run the apps of examples/c and examples/spinel on one table of C and spinel kernels, on the #{vm} VM"
    task("mixed:#{vm}") { check "test:mixed:#{vm}" }
  end
end

namespace :examples do
  {
    'posix' => 'Run app.rb on PicoRuby for this machine and compare its output with expected.txt',
    'spinel:posix' => 'Run examples/spinel/app.rb, with the kernels spec.kernel builds from examples/spinel/kernel.rb, on PicoRuby for this machine',
    'esp32' => 'Build the ESP32-S3 firmware that runs app.rb, run it on QEMU and compare its output with expected.txt (needs the ESP-IDF environment)',
    'spinel:esp32' => 'Build the ESP32-S3 firmware that runs examples/spinel/app.rb, run it on QEMU and compare its output (needs the ESP-IDF environment)',
    'rp2040' => 'Build the Raspberry Pi Pico 2 W firmware that runs app.rb',
    'c:posix' => 'Run the apps of examples/c, with the kernels spec.c_kernel builds from examples/c/text.c, on PicoRuby for this machine (needs clang)',
    'c:esp32' => 'Build the ESP32-S3 firmware that runs examples/c/app.rb, run it on QEMU and compare its output (needs the ESP-IDF environment and clang)',
    'c:rp2040' => 'Build the Raspberry Pi Pico 2 W firmware that runs examples/c/app.rb (needs clang)',
    'macos' => "Run examples/macos/app.rb, which reads the text of a picture with Apple's Vision on the other core (needs macOS and swiftc)"
  }.each do |example, description|
    desc "#{description}, on both VMs"
    task(example) { check(*VMS.map { |vm| "examples:#{example}:#{vm}" }) }

    VMS.each do |vm|
      desc "#{description}, on the #{vm} VM"
      task("#{example}:#{vm}") { check "examples:#{example}:#{vm}" }
    end
  end
end
