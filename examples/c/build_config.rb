vm = ENV.fetch('PICORB_VM', 'mruby')

MRuby::Build.new(ENV.fetch('C_TARGET', "multicore-c-#{vm}")) do |conf|
  conf.toolchain :gcc

  conf.cc.defines << 'PICORB_PLATFORM_POSIX'
  conf.gem gemdir: File.expand_path('../..', __dir__) do |spec|
    spec.c_kernel 'text', headers: ["#{__dir__}/text.h"], sources: ["#{__dir__}/text.c"]
    spec.task 'Text.scan', priority: 2
    if ENV['SPINEL_KERNEL']
      path, entries = ENV['SPINEL_KERNEL'].split(':', 2)
      spec.kernel path, entries.split(',')
      spec.task 'Beat.tick', priority: 2
    end
  end
  conf.gem gemdir: __dir__
  conf.gem gemdir: ENV['SPINEL_VM_GEM'] if ENV['SPINEL_VM_GEM']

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
