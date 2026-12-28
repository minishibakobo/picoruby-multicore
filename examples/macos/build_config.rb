require 'json'

vm = ENV.fetch('PICORB_VM', 'mruby')

MRuby::Build.new("multicore-macos-#{vm}") do |conf|
  conf.toolchain :gcc

  conf.cc.defines << 'PICORB_PLATFORM_POSIX'
  conf.gem gemdir: File.expand_path('../..', __dir__) do |spec|
    spec.c_kernel 'ocr', headers: ["#{__dir__}/ocr.h"], archives: [ENV.fetch('OCR_LIB')]
  end
  conf.gem gemdir: __dir__

  if RUBY_PLATFORM.include?('darwin')
    swift = JSON.parse(IO.popen(%w[xcrun swiftc -print-target-info], &:read)).fetch('paths')
    conf.linker.flags.concat(swift.fetch('runtimeLibraryPaths').map { "-L#{_1}" })
    conf.linker.flags.concat(%w[-L/usr/lib/swift -Wl,-rpath,/usr/lib/swift])
    conf.linker.flags.concat(%w[Foundation CoreGraphics ImageIO Vision].map { "-framework #{_1}" })
  end

  if vm == 'mruby'
    conf.cc.defines << 'MRB_TICK_UNIT=4'
    conf.cc.defines << 'MRB_TIMESLICE_TICK_COUNT=3'
    conf.cc.defines << 'MRB_INT64'
    conf.cc.defines << 'MRB_NO_BOXING'
    conf.cc.defines << 'MRB_UTF8_STRING'
    conf.picoruby
  else
    conf.cc.defines << 'MRBC_TICK_UNIT=4'
    conf.cc.defines << 'MRBC_TIMESLICE_TICK_COUNT=3'
    conf.cc.defines << 'PICORB_INT64'
    conf.cc.defines << 'MRBC_USE_STRING_UTF8'
    conf.femtoruby(alloc_estalloc: false)
  end

  conf.gembox 'minimum'
  conf.gembox 'core'
end
