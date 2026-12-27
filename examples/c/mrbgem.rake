require "#{ENV.fetch('C_MRBGEM_DIR')}/lib/c_mrbgem"

CMrbgem::Build.gem('text',
  headers: ["#{__dir__}/text.h"],
  sources: ["#{__dir__}/text.c"],
  tool: ENV.fetch('SPINEL_MRBGEM_DIR'))
