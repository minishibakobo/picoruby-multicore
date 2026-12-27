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
  # the C libraries +c+, each a name and the options of `spec.c_kernel`.
  def setup(spec, ruby, c)
    tool = MulticoreSpinel.checkout(File.join(spec.build.build_dir, 'spinel-mrbgem'))
    MulticoreSpinel.load_spinel_mrbgem(tool)
    MulticoreC.load_c_mrbgem(MulticoreC.checkout(File.join(spec.build.build_dir, 'c-mrbgem-checkout'))) unless c.empty?
    dir = File.join(spec.build_dir, 'kernel')
    built = ruby ? [MulticoreSpinel.library(spec, *ruby, File.join(dir, 'spinel'))] : []
    built += c.map { |name, options| MulticoreC.library(spec, name, options, File.join(dir, 'c', name), tool) }
    tables = File.join(dir, 'table')
    objdir = File.join(dir, 'obj')
    table = File.join(tables, 'multicore_kernels.c')
    text = table(built.map(&:first))
    FileUtils.mkdir_p(tables)
    File.write(table, text) unless File.file?(table) && File.read(table) == text
    spec.cc.define_rules(objdir, tables) { spec.cc.clone.tap { |cc| cc.include_paths.concat(built.map(&:last)) } }
    inputs = [spec.objfile(File.join(objdir, 'multicore_kernels')), *built.map { _1[1] }]
    out = spec.objfile(File.join(dir, 'kernels'))
    Rake::FileTask.define_task(out => [*inputs, __FILE__]) { SpinelMrbgem::Mrbgem.seal(spec.build, out, inputs, ['multicore_kernels']) }
    spec.objs << out
  end

  # The C of the table over the entries of each of +libs+.
  def table(libs)
    names = libs.flat_map { |lib| lib.entries.map(&:name) }
    twice = names.select { names.count(_1) > 1 }.uniq
    raise "picoruby-multicore looks kernels up by method name, and more than one module has #{twice.join(', ')}" unless twice.empty?
    <<~C
      #include "multicore.h"
      #include "multicore_wire.h"
      #{libs.map { |lib| "#include \"spinel_mrbgem/#{lib.name}.h\"" }.join("\n")}

      #{libs.flat_map { |lib| lib.entries.map { call(lib, _1) } }.join("\n")}
      const multicore_kernel_t multicore_kernels[] = {
      #{libs.flat_map { |lib| lib.entries.map { row(lib, _1) } }.join}  { NULL, NULL, NULL, NULL, NULL }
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

  def row(lib, e)
    f = "#{lib.name}_#{e.func}"
    "  { \"#{e.name}\", #{f}_call, #{f}_signature, #{lib.name}_init, #{lib.name}_error_message },\n"
  end
end
