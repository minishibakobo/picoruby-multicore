require "digest"
require "fileutils"
require "open3"
require "rake"
require_relative "../../kernels/build"
require_relative "../support/vm_build"

spinel_mrbgem, spinel, out = ARGV
here = __dir__
host = File.join(out, "host")
stamp = File.join(out, "host.stamp")

def check(host)
  got, = Open3.capture2e(host)
  want = File.read(File.join(__dir__, "expected.txt"))
  abort "test/spinel: the output differs from test/spinel/expected.txt\n--- got\n#{got}--- expected\n#{want}" unless got == want
  puts "test/spinel: ok"
end

# The host is compiled again when the content of what it is made from differs
inputs = [__FILE__, *Dir[File.join(here, "{calc.rb,host.c}"), File.join(here, "../../{include,kernels,spinel}/*"), File.join(spinel_mrbgem, "lib/**/*.rb")].sort,
          *[spinel, *Dir[File.join(File.dirname(spinel), "{bin,lib}/**/*")].sort].select { File.file?(_1) }]
settings = [RUBY_DESCRIPTION, Open3.capture2e("cc", "--version").first, *VMBuild::VARIABLES.map { "#{_1}=#{ENV[_1]}" }]
id = Digest::SHA256.hexdigest((settings + inputs.map { "#{_1} #{Digest::SHA256.file(_1).hexdigest}" }).join("\n"))
if File.exist?(host) && File.exist?(stamp) && File.read(stamp) == id
  check(host)
  exit
end

MulticoreSpinel.load_spinel_mrbgem(spinel_mrbgem)
entries = %w[Calc.add Calc.half Calc.greet Calc.even? Calc.check Calc.nully Calc.blen Calc.ignore Calc.slot Calc.count Calc.tick]
lib = SpinelMrbgem::Spinel.new(bin: spinel).compile(File.join(here, "calc.rb"), entries, name: MulticoreSpinel::NAME)
gen = File.join(out, "gen")
FileUtils.rm_rf(out)
SpinelMrbgem::Mrbgem.generate(lib, gen)
table = File.join(out, "multicore_kernels.c")
File.write(table, MulticoreKernels.table([lib], "Calc.tick" => { core: 1, priority: 3, stack: 6144, psram: true }))
begin
  MulticoreKernels.table([lib], "Calc.half" => { core: 1, priority: 1, stack: 8192, psram: false })
  abort "test/spinel: a task that takes a Float got a table"
rescue RuntimeError => e
  abort "test/spinel: #{e.message}" unless e.message.include?("the task Calc.half is (Float) -> Float")
end

sources = Dir[File.join(gen, "src", "*.c")].reject { File.basename(_1) == "binding.c" } + [table]
defines, includes, cflags = SpinelMrbgem::Mrbgem.compile_flags(lib, gen)
flags = defines.map { "-D#{_1}" } + includes.map { "-I#{_1}" } + cflags + ["-I#{File.join(here, '../../include')}"]
libs = lib.libs | (RbConfig::CONFIG["host_os"].include?("linux") ? ["crypt"] : [])
log, status = Open3.capture2e("cc", "-O1", "-w", *flags, File.join(here, "host.c"), *sources, *lib.ldflags,
                              *libs.map { "-l#{_1}" }, "-o", host)
abort "test/spinel: the host does not compile\n#{log}" unless status.success?
File.write(stamp, id)
check(host)
