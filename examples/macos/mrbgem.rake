require "#{ENV.fetch('C_MRBGEM_DIR')}/lib/c_mrbgem"

CMrbgem::Build.gem('ocr',
  headers: ["#{__dir__}/ocr.h"],
  archives: [ENV.fetch('OCR_LIB')],
  tool: ENV.fetch('SPINEL_MRBGEM_DIR'))
