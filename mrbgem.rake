require_relative 'spinel/kernel'

MRuby::Gem::Specification.new('picoruby-multicore') do |spec|
  spec.license = 'MIT'
  spec.author  = 'bash0C7'
  spec.summary = 'Run kernels on another core by name: Multicore.run(:name, args...)'

  spec.require_name = 'multicore'

  spec.add_dependency 'picoruby-msgpack', github: 'minishibakobo/picoruby-msgpack', branch: 'main'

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

  def spec.task(entry, core: 1, priority: 1, stack: 8192, psram: false)
    (@spinel_tasks ||= {})[entry] = { core:, priority:, stack:, psram: }
  end

  def spec.no_kernels
    @no_kernels = true
  end

  spec.post_user_config do
    raise 'picoruby-multicore: spec.task names a method of the file that spec.kernel gives' if @spinel_tasks && !@spinel_kernel
    raise 'picoruby-multicore: spec.no_kernels and spec.kernel exclude each other' if @no_kernels && @spinel_kernel
    MulticoreSpinel.setup(self, *@spinel_kernel, tasks: @spinel_tasks || {}) if @spinel_kernel
    objs << "#{dir}/spinel/no_kernels.c".relative_path_from(dir).pathmap("#{build_dir}/%X.o") if @no_kernels
  end
end
