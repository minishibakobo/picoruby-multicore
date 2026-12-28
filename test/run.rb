# Runs the checks named, side by side: ruby test/run.rb test:picoruby examples:posix:mruby
# Each check writes the output of its commands to build/logs/ and prints it when it fails.
require 'json'
require_relative '../kernels/build'
require_relative 'support/vm_build'

ROOT = File.realpath('..', __dir__)
BUILD = File.join(ROOT, 'build')
EXAMPLES = File.join(ROOT, 'examples')
PICORUBY = ['https://github.com/picoruby/picoruby.git', '09dbb9d040f47916896aae265a44b62241381e14', %w[
  mrbgems/mruby-bin-mrbc mrbgems/mruby-compiler mrbgems/picoruby-machine/lib/estalloc
  mrbgems/picoruby-mruby/lib/mruby mrbgems/picoruby-mrubyc/lib/mrubyc mrbgems/picoruby-littlefs/lib/littlefs
]].freeze # 4.1.0. littlefs is for the boards on the mruby/c VM
PICO_SDK = 'mrbgems/picoruby-r2p2/lib/pico-sdk'.freeze
PICOTEST_PARALLEL = ['https://github.com/minishibakobo/picoruby-picotest-parallel.git', '78906f9824e2af95832fbb9ae1cc70794f3f5f78'].freeze
SPINEL_ENTRIES = %w[Calc.fib Calc.half Calc.greet Calc.div Beat.beats].freeze
VMS = { 'mruby' => 'picoruby', 'mrubyc' => 'femtoruby' }.freeze
TEST_VMS = { 'picoruby' => 'picoruby', 'picoruby-int32' => 'picoruby', 'femtoruby' => 'femtoruby', 'picoruby32' => 'picoruby' }.freeze
KERNEL_BUILD = %w[kernels/build.rb spinel/kernel.rb c/kernel.rb].map { |file| File.join(ROOT, file) }.freeze
EXAMPLE_KERNEL = File.join(EXAMPLES, 'spinel', 'kernel.rb')
QEMU_TIMEOUT = 120
CHECKS = {}

def check(name, &block) = CHECKS[name] = block

# Two checks that run side by side can need the same one
ONCE = Hash.new { |all, key| all[key] = Mutex.new }
MADE = {}
def once(key)
  ONCE[key].synchronize { MADE.fetch(key) { MADE[key] = yield } }
end

def picoruby = once(:picoruby) { Checkout.fetch(BUILD, *PICORUBY) }

# spinel-mrbgem at the commit of spinel/kernel.rb, and spinel at the commit that spinel-mrbgem pins
def spinel_mrbgem
  once(:spinel_mrbgem) { ENV['SPINEL_MRBGEM_DIR'] || Checkout.fetch(BUILD, MulticoreSpinel::REPO, MulticoreSpinel::COMMIT) }
end

def c_mrbgem = once(:c_mrbgem) { ENV['C_MRBGEM_DIR'] || Checkout.fetch(BUILD, MulticoreC::REPO, MulticoreC::COMMIT) }

def spinel
  once(:spinel) do
    next File.join(ENV['SPINEL_DIR'], 'spinel') if ENV['SPINEL_DIR']

    dir = Checkout.fetch(BUILD, 'https://github.com/matz/spinel.git', File.read(File.join(spinel_mrbgem, 'spinel.pin')).strip)
    made = File.join(dir, '.git', 'made')
    unless File.exist?(made)
      log = File.join(BUILD, 'logs', 'spinel.log')
      run log, 'make', '-C', dir, 'deps'
      run log, 'make', '-C', dir, "-j#{Etc.nprocessors}"
      FileUtils.touch(made)
    end
    File.join(dir, 'spinel')
  end
end

def run(log, *command, env: {})
  File.write(log, "$ #{command.join(' ')}\n", mode: 'a')
  system(env, *command, out: [log, 'a'], err: [:child, :out]) || raise("failed: #{command.join(' ')}\n#{File.read(log)}")
end

def compare(output, expected)
  want = File.read(expected)
  raise "the output differs from #{expected.delete_prefix("#{ROOT}/")}\n--- got\n#{output}--- expected\n#{want}" unless output == want
end

def vm(target, config, gems: {}, **)
  VMBuild.new(source: picoruby, target: target, config: File.join(ROOT, config), gems: { 'picoruby-multicore' => ROOT, **gems }, **)
end

def app_output(vm, bin, app)
  output = IO.popen([vm.bin(bin), File.join(EXAMPLES, app)], err: [:child, :out], &:read)
  output.dup.force_encoding('UTF-8')
end

TEST_VMS.each do |config, bin|
  check "test:#{config}" do
    built = vm("multicore-test-#{config}", "test/build_config/#{config}.rb", gems: { 'multicore-fake_kernels' => File.join(__dir__, 'support') })
    built.build(built.bin(bin))
    parallel = once(:picotest_parallel) { Checkout.fetch(BUILD, *PICOTEST_PARALLEL) }
    libraries = [File.join(picoruby, 'mrbgems/picoruby-picotest/mrblib'), File.join(parallel, 'mrblib')]
    output, passed = built.picotest(bin, __dir__, libraries, require_name: 'multicore')
    raise output unless passed

    output[/Total: (.*)/, 1]
  end
end

check 'test:c' do |log|
  run log, File.join(__dir__, 'c', 'run.sh')
end

check 'test:spinel' do |log|
  run log, RbConfig.ruby, File.join(__dir__, 'spinel', 'run.rb'), spinel_mrbgem, spinel, File.join(BUILD, 'tmp', 'spinel')
end

# The gem that spinel-mrbgem writes over the kernel, through which the VM calls it on its own core
def spinel_vm_gem(log)
  dir = File.join(BUILD, 'spinel-gems')
  once(:spinel_vm_gem) do
    run log, RbConfig.ruby, File.join(spinel_mrbgem, 'spinel-mrbgem.rb'), EXAMPLE_KERNEL, *SPINEL_ENTRIES, '-o', 'calc', '-d', dir,
        env: { 'SPINEL' => spinel }
    File.join(dir, 'picoruby-calc')
  end
end

C_GEM = { 'picoruby-text' => File.join(EXAMPLES, 'c') }.freeze
def c_env = { 'SPINEL_MRBGEM_DIR' => spinel_mrbgem, 'C_MRBGEM_DIR' => c_mrbgem }
def c_board_env = { 'C_KERNEL' => File.join(EXAMPLES, 'c'), **c_env }

# Builds examples/c for this machine and compares the output of each of the apps with its expected.txt
def run_c_posix(target, name, apps, gems: C_GEM, files: [], env: {})
  built = vm(target, 'examples/c/build_config.rb', gems: gems, files: [*KERNEL_BUILD, *files],
                                                   env: { 'PICORB_VM' => name, 'C_TARGET' => target, **c_env, **env })
  bin = VMS.fetch(name)
  built.build(built.bin(bin))
  apps.each { |app| compare(app_output(built, bin, File.join(app, 'app.rb')), File.join(EXAMPLES, app, 'expected.txt')) }
end

def spinel_env(vm_gem) = { 'SPINEL' => spinel, 'SPINEL_MRBGEM_DIR' => spinel_mrbgem, 'SPINEL_VM_GEM' => vm_gem }

VMS.each do |name, bin|
  check "examples:posix:#{name}" do
    built = vm("multicore-example-#{name}", 'examples/posix/build_config.rb', env: { 'PICORB_VM' => name },
                                                                             gems: { 'multicore-example_kernels' => File.join(EXAMPLES, 'kernels') })
    built.build(built.bin(bin))
    compare app_output(built, bin, 'app.rb'), File.join(EXAMPLES, 'expected.txt')
  end

  check "examples:spinel:posix:#{name}" do |log|
    vm_gem = spinel_vm_gem(log)
    built = vm("multicore-spinel-#{name}", 'examples/spinel/build_config.rb', gems: { 'picoruby-calc' => vm_gem }, files: [*KERNEL_BUILD, EXAMPLE_KERNEL],
                                                                             env: { 'PICORB_VM' => name, **spinel_env(vm_gem) })
    built.build(built.bin(bin))
    compare app_output(built, bin, 'spinel/app.rb'), File.join(EXAMPLES, 'spinel', 'expected.txt')
  end
end

# Builds libmruby for a board and writes what the firmware build needs to the directory it returns
def build_board(platform, name, vm_name, app: File.join(EXAMPLES, 'app.rb'), gems: {}, files: [], env: {})
  out = File.join(BUILD, "#{name}-#{vm_name}")
  built = vm("multicore-#{name}-#{vm_name}", "examples/#{platform}/build_config.rb",
             gems: gems, files: [app, File.join(EXAMPLES, 'board', 'board.rake'), *files],
             env: { 'PICORB_VM' => vm_name, 'BOARD_TARGET' => "multicore-#{name}-#{vm_name}", 'BOARD_PLATFORM' => platform,
                    'BOARD_OUT' => out, 'BOARD_APP' => app, **env },
             arguments: ['--rakelibdir', File.join(EXAMPLES, 'board'), 'all', 'board'])
  built.build(*%w[app.c libmruby.txt libs.txt ports.txt includes.txt defines.txt].map { |file| File.join(out, file) })
  out
end

def run_esp32(log, out, expected)
  want = File.read(expected)
  idf = File.join(out, 'idf')
  run log, 'idf.py', '-C', File.join(EXAMPLES, 'esp32'), '-B', idf, '-D', 'IDF_TARGET=esp32s3',
      '-D', "SDKCONFIG=#{idf}/sdkconfig", '-D', "BOARD_OUT=#{out}", 'build'
  flash_mb = File.read(File.join(idf, 'sdkconfig'))[/^CONFIG_ESPTOOLPY_FLASHSIZE="(\d+)MB"/, 1]
  flash = "\xff".b * (Integer(flash_mb) << 20)
  JSON.parse(File.read(File.join(idf, 'flasher_args.json')))['flash_files'].each do |addr, path|
    image = File.binread(File.join(idf, path))
    flash[Integer(addr, 16), image.bytesize] = image
  end
  File.binwrite(File.join(idf, 'flash.bin'), flash)
  uart = run_qemu(File.join(idf, 'flash.bin'), want.lines.last)
  File.write(File.join(out, 'uart.log'), uart)
  lines = uart.lines.grep_v(/\A(\e\[[\d;]*m)?[IWE] \(\d+\) /)
  first = lines.index(want.lines.first)
  last = lines.rindex(want.lines.last)
  compare(first && last ? lines[first..last].join : uart, expected)
end

def link_rp2040(log, out)
  sdk = once(:pico_sdk) do
    commit = IO.popen(['git', '-C', picoruby, 'rev-parse', "HEAD:#{PICO_SDK}"], &:read).strip
    Checkout.fetch(BUILD, 'https://github.com/raspberrypi/pico-sdk.git', commit, %w[lib/tinyusb])
  end
  cmake = File.join(out, 'cmake')
  run log, 'cmake', '-S', File.join(EXAMPLES, 'rp2040'), '-B', cmake, '-D', 'PICO_BOARD=pico2_w',
      '-D', "PICO_SDK_PATH=#{sdk}", '-D', "BOARD_OUT=#{out}"
  run log, 'cmake', '--build', cmake
  elf = File.join(cmake, 'multicore_example.elf')
  symbols = IO.popen(['arm-none-eabi-nm', elf], &:read)
  raise "the worker loop is not in RAM in #{elf}" unless symbols.match?(/^2\h{7} t worker_main$/)

  File.join(cmake, 'multicore_example.uf2')
end

def run_qemu(flash, last_line)
  uart = +''
  IO.popen(['qemu-system-xtensa', '-M', 'esp32s3', '-nographic', '-serial', 'mon:stdio',
            '-drive', "file=#{flash},if=mtd,format=raw",
            '-global', 'driver=timer.esp32s3.timg,property=wdt_disable,value=true'], err: [:child, :out]) do |io|
    deadline = Time.now + QEMU_TIMEOUT
    until uart.gsub("\r\n", "\n").include?(last_line)
      left = deadline - Time.now
      break if left <= 0 || io.wait_readable(left).nil?

      begin
        uart << io.readpartial(4096)
      rescue EOFError
        break
      end
    end
    Process.kill(:TERM, io.pid)
  end
  uart.gsub("\r\n", "\n")
end

VMS.each_key do |name|
  example_kernels = { 'multicore-example_kernels' => File.join(EXAMPLES, 'kernels') }

  check "examples:esp32:#{name}" do |log|
    run_esp32(log, build_board('esp32', 'esp32', name, gems: example_kernels), File.join(EXAMPLES, 'expected.txt'))
  end

  check "examples:spinel:esp32:#{name}" do |log|
    vm_gem = spinel_vm_gem(log)
    out = build_board('esp32', 'esp32-spinel', name, app: File.join(EXAMPLES, 'spinel', 'app.rb'), gems: { 'picoruby-calc' => vm_gem },
                                                     files: [*KERNEL_BUILD, EXAMPLE_KERNEL],
                                                     env: { 'SPINEL_KERNEL' => EXAMPLE_KERNEL, 'SPINEL_ENTRIES' => SPINEL_ENTRIES.join(','),
                                                            **spinel_env(vm_gem) })
    run_esp32(log, out, File.join(EXAMPLES, 'spinel', 'expected.txt'))
  end

  check "examples:c:esp32:#{name}" do |log|
    out = build_board('esp32', 'esp32-c', name, app: File.join(EXAMPLES, 'c', 'app.rb'), gems: C_GEM, files: KERNEL_BUILD, env: c_board_env)
    run_esp32(log, out, File.join(EXAMPLES, 'c', 'expected.txt'))
  end

  check "examples:rp2040:#{name}" do |log|
    link_rp2040(log, build_board('rp2040', 'rp2040', name, gems: example_kernels))
  end

  check "examples:c:rp2040:#{name}" do |log|
    link_rp2040(log, build_board('rp2040', 'rp2040-c', name, app: File.join(EXAMPLES, 'c', 'app.rb'), gems: C_GEM, files: KERNEL_BUILD, env: c_board_env))
  end
end

VMS.each do |name, bin|
  check("examples:c:posix:#{name}") { run_c_posix("multicore-c-#{name}", name, %w[c c/task]) }

  check "test:mixed:#{name}" do |log|
    vm_gem = spinel_vm_gem(log)
    run_c_posix("multicore-mixed-#{name}", name, %w[c c/task spinel], gems: { **C_GEM, 'picoruby-calc' => vm_gem }, files: [EXAMPLE_KERNEL],
                                                                      env: { 'SPINEL_KERNEL' => "#{EXAMPLE_KERNEL}:#{SPINEL_ENTRIES.join(',')}", **spinel_env(vm_gem) })
  end

  check "examples:macos:#{name}" do |log|
    dir = File.join(EXAMPLES, 'macos')
    lib = once(:ocr) do
      made = File.join(BUILD, 'macos', 'libocr.a')
      FileUtils.mkdir_p(File.dirname(made))
      run log, 'xcrun', 'swiftc', '-O', '-parse-as-library', '-emit-library', '-static', '-module-name', 'Ocr', File.join(dir, 'ocr.swift'), '-o', made
      made
    end
    built = vm("multicore-macos-#{name}", 'examples/macos/build_config.rb', gems: { 'picoruby-ocr' => dir }, files: [*KERNEL_BUILD, File.join(dir, 'ocr.swift')],
                                                                            env: { 'PICORB_VM' => name, 'OCR_LIB' => lib, **c_env })
    built.build(built.bin(bin))
    output = IO.popen([built.bin(bin), 'app.rb'], chdir: dir, err: [:child, :out], &:read)
    compare(output.dup.force_encoding('UTF-8'), File.join(dir, 'expected.txt'))
  end
end

names = ARGV
unknown = names - CHECKS.keys
abort "usage: ruby test/run.rb CHECK...\nThe checks are:\n  #{CHECKS.keys.join("\n  ")}" if names.empty? || !unknown.empty?

$stdout.sync = true
FileUtils.mkdir_p(File.join(BUILD, 'logs'))
passed = names.map do |name|
  Thread.new do
    log = File.join(BUILD, 'logs', "#{name.tr(':', '-')}.log")
    FileUtils.rm_f(log)
    note = CHECKS.fetch(name).call(log)
    puts "#{name}: ok#{" (#{note})" if note.is_a?(String)}"
    true
  rescue StandardError => e
    puts "#{name}: failed\n#{e.message}"
    false
  end
end
exit passed.map(&:value).all?
