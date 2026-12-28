require_relative 'kernels/build'

MRuby::Gem::Specification.new('picoruby-multicore') do |spec|
  spec.license = 'MIT'
  spec.author  = 'bash0C7'
  spec.summary = 'Run kernels on another core by name: Multicore.run(:name, args...)'

  spec.require_name = 'multicore'

  spec.add_dependency 'picoruby-msgpack', github: 'minishibakobo/picoruby-msgpack', checksum_hash: '05f47f9e8cee9d259e2ed52cf2a703a5a462ac4b'

  spec.cc.include_paths << "#{dir}/include"

  if build.posix?
    spec.linker.libraries << 'pthread'
    %w[multicore multicore_task].each do |port|
      spec.objs << "#{dir}/ports/posix/#{port}.c".relative_path_from(dir).pathmap("#{build_dir}/%X.o")
    end
  end

  def spec.kernel(path, entries)
    raise 'picoruby-multicore takes one spinel kernel file; require_relative the others from it' if @spinel_kernel
    @spinel_kernel = [File.expand_path(path), entries]
  end

  def spec.c_kernel(name, **options)
    (@c_kernels ||= {})[name] = options
  end

  def spec.task(entry, core: 1, priority: 1, stack: 8192, psram: false)
    (@kernel_tasks ||= {})[entry] = { core:, priority:, stack:, psram: }
  end

  def spec.no_kernels
    @no_kernels = true
  end

  spec.post_user_config do
    kernels = @spinel_kernel || @c_kernels
    raise 'picoruby-multicore: spec.task names a kernel of spec.kernel or spec.c_kernel' if @kernel_tasks && !kernels
    raise 'picoruby-multicore: spec.no_kernels excludes spec.kernel and spec.c_kernel' if @no_kernels && kernels
    MulticoreKernels.setup(self, @spinel_kernel, @c_kernels.to_h, @kernel_tasks.to_h) if kernels
    objs << "#{dir}/kernels/no_kernels.c".relative_path_from(dir).pathmap("#{build_dir}/%X.o") if @no_kernels
  end
end
