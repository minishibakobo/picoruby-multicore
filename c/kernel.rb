module MulticoreC
  REPO = 'https://github.com/minishibakobo/c-mrbgem.git'
  COMMIT = 'ab98862b8814c8085a2b4e9d44a4726d1d044f35134406e06b8142f8169b15b3'

  module_function

  def checkout(dir)
    return ENV['C_MRBGEM_DIR'] if ENV['C_MRBGEM_DIR']
    MulticoreKernels.fetch(REPO, COMMIT, dir)
  end

  def load_c_mrbgem(dir)
    require File.join(dir, 'lib/c_mrbgem') unless defined?(CMrbgem::Build)
    return if CMrbgem::Build.respond_to?(:entries)
    raise "the c-mrbgem this build has loaded cannot build a kernel; use c-mrbgem #{COMMIT} or later"
  end

  # The library of C functions, one object of it, and the include directory of its header.
  def library(spec, name, options, dir, tool)
    CMrbgem::Build.entries(spec, name, dir: dir, tool: tool, **options)
  end
end
