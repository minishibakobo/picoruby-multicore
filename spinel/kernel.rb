require 'fileutils'

module MulticoreSpinel
  REPO = 'https://github.com/minishibakobo/spinel-mrbgem.git'
  COMMIT = 'c5b55d6ee5a2e48f02e0fd56270b058248d6aadf'
  NAME = 'kernel'

  module_function

  def checkout(dir)
    return ENV['SPINEL_MRBGEM_DIR'] if ENV['SPINEL_MRBGEM_DIR']
    MulticoreKernels.fetch(REPO, COMMIT, dir)
  end

  def load_spinel_mrbgem(dir)
    lib = File.join(dir, 'lib')
    $LOAD_PATH.unshift(lib) unless $LOAD_PATH.include?(lib)
    require 'spinel_mrbgem'
    loaded = File.dirname($LOADED_FEATURES.find { _1.end_with?('/spinel_mrbgem.rb') })
    sources = ->(root) { Dir.glob('**/*.rb', base: root).sort.to_h { [_1, File.read(File.join(root, _1))] } }
    return if sources.(loaded) == sources.(lib)
    raise "#{loaded} is another spinel-mrbgem than #{lib}; write this build's spinel-mrbgem gem with spinel-mrbgem #{COMMIT}"
  end

  # The library of a spinel kernel, one object of it, and the include directory of its header.
  def library(spec, kernel, entries, dir)
    mrbgem = SpinelMrbgem::Mrbgem
    lib = SpinelMrbgem::Spinel.new.compile(kernel, entries, name: NAME, cc: mrbgem.target_cc(spec.build))
    gen = File.join(dir, 'gen')
    objdir = File.join(dir, 'obj')
    mrbgem.generate(lib, gen)
    spec.cc.define_rules(objdir, File.join(gen, 'src')) { mrbgem.add_flags(spec.cc.clone, lib, gen).tap { _1.flags << '-fno-common' } }
    mrbgem.link(spec, lib, spec.objfile(File.join(objdir, 'newlib', 'sp_newlib')))
    sources = Dir[File.join(gen, 'src', '*.c')].sort - [File.join(gen, 'src', 'binding.c')]
    objs = sources.map { spec.objfile(File.join(objdir, File.basename(_1, '.c'))) }
    out = spec.objfile(File.join(dir, 'sealed'))
    names = mrbgem.exports(lib, mrubyc: false).grep_v(/\Amrb_/)
    Rake::FileTask.define_task(out => objs) { mrbgem.seal(spec.build, out, objs, names) }
    [lib, out, File.join(gen, 'include')]
  end
end
