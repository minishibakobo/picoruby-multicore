require 'fileutils'
require_relative '../spinel/kernel'
require_relative '../c/kernel'

# Builds the kernel table of a build: `multicore_kernels` over a spinel kernel and C libraries.
module MulticoreKernels
  module_function

  # The checkout of the git repository +repo+ at +commit+ in +dir+.
  def fetch(repo, commit, dir)
    head = File.directory?(File.join(dir, '.git')) && IO.popen(['git', '-C', dir, 'rev-parse', 'HEAD'], &:read).strip
    return dir if head == commit
    FileUtils.rm_rf(dir)
    Rake::FileUtilsExt.sh 'git', 'init', '-q', "--object-format=#{commit.size == 64 ? 'sha256' : 'sha1'}", dir
    Rake::FileUtilsExt.sh 'git', '-C', dir, 'fetch', '-q', '--depth', '1', repo, commit
    Rake::FileUtilsExt.sh 'git', '-C', dir, 'checkout', '-q', 'FETCH_HEAD'
    dir
  end

  # Adds to +spec+ one object with the table over the spinel kernel +ruby+, a path and its entries or nil, and
  # the C libraries +c+, each a name and the options of `spec.c_kernel`. +tasks+ has, by `Module.method`, the
  # kernels that can keep running, and how; those no C library has are methods of the spinel kernel.
  def setup(spec, ruby, c, tasks)
    refuse_vm_malloc(spec.build)
    tool = MulticoreSpinel.checkout(File.join(spec.build.build_dir, 'spinel-mrbgem'))
    MulticoreSpinel.load_spinel_mrbgem(tool)
    MulticoreC.load_c_mrbgem(MulticoreC.checkout(File.join(spec.build.build_dir, 'c-mrbgem-checkout'))) unless c.empty?
    dir = File.join(spec.build_dir, 'kernel')
    built = c.map { |name, options| MulticoreC.library(spec, name, options, File.join(dir, 'c', name), tool) }
    if ruby
      kernel, entries = ruby
      in_ruby = tasks.keys - built.flat_map { |lib, *| lib.entries.map { |e| "#{e.mod}.#{e.name}" } }
      built.unshift(MulticoreSpinel.library(spec, kernel, entries | in_ruby, File.join(dir, 'spinel')))
    end
    tables = File.join(dir, 'table')
    objdir = File.join(dir, 'obj')
    table = File.join(tables, 'multicore_kernels.c')
    text = table(built.map(&:first), tasks)
    FileUtils.mkdir_p(tables)
    File.write(table, text) unless File.file?(table) && File.read(table) == text
    spec.cc.define_rules(objdir, tables) { spec.cc.clone.tap { |cc| cc.include_paths.concat(built.map(&:last)) } }
    inputs = [spec.objfile(File.join(objdir, 'multicore_kernels')), *built.map { _1[1] }]
    out = spec.objfile(File.join(dir, 'kernels'))
    Rake::FileTask.define_task(out => [*inputs, __FILE__]) { SpinelMrbgem::Mrbgem.seal(spec.build, out, inputs, ['multicore_kernels']) }
    spec.objs << out
  end

  # Stops a mruby/c build for this machine whose `malloc` takes from the VM's heap, which has no lock: a kernel
  # allocates on another thread than the VM.
  def refuse_vm_malloc(build)
    defines = build.cc.defines.flatten
    return unless build.posix? && %w[PICORB_VM_MRUBYC PICORB_ALLOC_ESTALLOC MRBC_ALLOC_LIBC].all? { defines.include?(_1) }
    raise 'picoruby-multicore: conf.femtoruby puts the VM\'s heap, which has no lock, behind malloc, and a kernel ' \
          'allocates on another thread; use conf.femtoruby(alloc_estalloc: false)'
  end

  # The C of the table over the entries of each of +libs+, with +tasks+ as for #setup.
  def table(libs, tasks = {})
    names = libs.flat_map { |lib| lib.entries.map(&:name) }
    twice = names.select { names.count(_1) > 1 }.uniq
    raise "picoruby-multicore looks kernels up by method name, and more than one module has #{twice.join(', ')}" unless twice.empty?
    unknown = tasks.keys - libs.flat_map { |lib| lib.entries.map { |e| "#{e.mod}.#{e.name}" } }
    raise "picoruby-multicore: no kernel is named #{unknown.join(', ')}" unless unknown.empty?
    <<~C
      #include "multicore.h"
      #include "multicore_wire.h"
      #{libs.map { |lib| "#include \"spinel_mrbgem/#{lib.name}.h\"" }.join("\n")}

      #{libs.flat_map { |lib| lib.entries.map { |e| call(lib, e) + task(lib, e, tasks["#{e.mod}.#{e.name}"]) } }.join("\n")}
      const multicore_kernel_t multicore_kernels[] = {
      #{libs.flat_map { |lib| lib.entries.map { |e| row(lib, e, tasks.key?("#{e.mod}.#{e.name}")) } }.join}  { NULL, NULL, NULL, NULL, NULL, NULL }
      };
    C
  end

  def call(lib, e)
    args, ret = SpinelMrbgem::Glue.types(e)
    f = "#{lib.name}_#{e.func}"
    locals = args.each_with_index.map { |t, i| t.kind == :str ? "const char *s#{i}; size_t n#{i};" : "#{t.c} a#{i};" }
    locals << (ret.kind == :str ? 'const char *ret; size_t ret_len;' : "#{ret.c} ret;") unless ret.kind == :void
    reads = args.each_with_index.map { |t, i| t.kind == :str ? "multicore_get_str(&r, &s#{i}, &n#{i})" : "multicore_get_#{t.kind}(&r, &a#{i})" }
    pass = args.each_with_index.flat_map { |t, i| t.kind == :str ? ["s#{i}", "n#{i}"] : ["a#{i}"] }
    pass += ret.kind == :str ? ['&ret', '&ret_len'] : ['&ret'] unless ret.kind == :void
    put = case ret.kind
          when :void then 'multicore_put_nil(&w)'
          when :str then 'multicore_put_str(&w, ret, ret_len)'
          else "multicore_put_#{ret.kind}(&w, ret)"
          end
    <<~C
      static int32_t #{f}_call(const uint8_t *in, int32_t in_len, uint8_t *out, int32_t out_cap) {
        int s = 0;
        #{locals.join(' ')}
        (void)s;
        if (in_len < 0 || out_cap < 0) return MULTICORE_K_MALFORMED;
        multicore_in r = multicore_in_new(in, in_len);
        multicore_out w = multicore_out_new(out, out_cap);
        if (multicore_get_array(&r) != #{args.length}) return MULTICORE_K_MALFORMED;
      #{reads.map { "  if ((s = #{_1})) return s;\n" }.join}  if (!multicore_in_done(&r)) return MULTICORE_K_MALFORMED;
        if (#{f}(#{pass.join(', ')})) return MULTICORE_K_RAISED;
        #{put};
        return multicore_out_len(&w);
      }
      static const char *#{f}_signature(void) { return "#{SpinelMrbgem::Glue.signature(e)}"; }
    C
  end

  # The C that says how +e+ keeps running, or nothing without +how+.
  def task(lib, e, how)
    return '' unless how
    args, ret = SpinelMrbgem::Glue.types(e)
    unless args.empty? && ret.kind == :int
      raise "picoruby-multicore: the task #{e.mod}.#{e.name} is #{SpinelMrbgem::Glue.signature(e)}; a task is () -> Integer"
    end
    f = "#{lib.name}_#{e.func}"
    <<~C
      static const multicore_kernel_task_t #{f}_task = {
        #{f}, #{how[:core]}, #{how[:priority]}, #{how[:stack]}, #{how[:psram] ? 'true' : 'false'}
      };
    C
  end

  def row(lib, e, task)
    f = "#{lib.name}_#{e.func}"
    "  { \"#{e.name}\", #{f}_call, #{f}_signature, #{lib.name}_init, #{lib.name}_error_message, #{task ? "&#{f}_task" : 'NULL'} },\n"
  end
end
