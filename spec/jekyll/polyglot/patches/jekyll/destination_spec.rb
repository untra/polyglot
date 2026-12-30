require 'rspec/helper'
require 'tmpdir'

describe 'Localized build destinations (#323)' do
  around do |example|
    Dir.mktmpdir do |dir|
      @source = File.join(File.realpath(dir), 'source')
      Dir.mkdir(@source)
      example.run
    end
  end

  let(:destination) { File.expand_path(directory, @source) }
  let(:directory) { 'public' }
  let(:languages) { %w[en de] }
  let(:options) { {} }
  let(:site) do
    config = {
      'source' => @source, 'destination' => destination, 'quiet' => true,
      'languages' => languages, 'default_lang' => 'en', 'parallel_localization' => false
    }
    Jekyll::Site.new(Jekyll.configuration(config.merge(options)))
  end

  def write_source(path, content)
    file = File.join(@source, path)
    FileUtils.mkdir_p(File.dirname(file))
    File.write(file, content)
  end

  def inventory
    Dir.glob('**/*', base: destination).select { |path| File.file?(File.join(destination, path)) }
  end

  def expected_files
    languages.flat_map do |lang|
      prefix = lang == 'en' ? '' : "#{lang}/"
      ["#{prefix}index.html", "#{prefix}assets/example.txt"]
    end
  end

  before do
    write_source('index.html', "---\nlang: en\npermalink: /\n---\n{{ site.active_lang }}")
    write_source('assets/example.txt', 'asset')
  end

  ['public', 'build/public', '_site', '../public'].each do |path|
    context "when building to #{path}" do
      let(:directory) { path }

      it 'writes one page and asset per language' do
        site.process
        expect(inventory).to match_array(expected_files)
      end
    end
  end

  it 'renders the active language in each index' do
    site.process
    expect(File.read(File.join(destination, 'index.html'))).to eq('en')
    expect(File.read(File.join(destination, 'de/index.html'))).to eq('de')
  end

  it 'never reads the output as static source files' do
    site.process
    expect(site.static_files.map(&:relative_path)).to eq(['/assets/example.txt'])
    expect(File).not_to exist(File.join(destination, 'de/public'))
  end

  it 'keeps the same inventory across rebuilds', :aggregate_failures do
    2.times do
      site.process
      expect(inventory).to match_array(expected_files)
    end
  end

  context 'with multiple secondary languages' do
    let(:languages) { %w[en de fr] }

    it 'does not copy earlier languages into later ones' do
      site.process
      expect(inventory).to match_array(expected_files)
    end
  end

  context 'with the default language built before forking' do
    let(:options) { { 'parallel_localization' => true, 'serial_default_lang' => true } }

    it 'keeps the parent output out of the child build' do
      site.process
      expect(inventory).to match_array(expected_files)
    end
  end

  context 'with an existing destination exclusion' do
    let(:options) { { 'exclude' => ['public/'] } }

    it 'respects the manual exclusion' do
      site.process
      expect(inventory).to match_array(expected_files)
    end
  end

  context 'with user exclusions' do
    let(:options) { { 'exclude' => ['ignored/'], 'exclude_from_localization' => ['shared/'] } }

    it 'preserves excluded, shared and similarly named source directories' do
      write_source('ignored/file.txt', 'ignore')
      write_source('shared/file.txt', 'shared')
      write_source('public-assets/file.txt', 'localize')
      site.process
      expect(inventory).to include('shared/file.txt', 'public-assets/file.txt', 'de/public-assets/file.txt')
      expect(inventory).not_to include('ignored/file.txt', 'de/ignored/file.txt', 'de/shared/file.txt')
    end
  end

  context 'with a nested destination' do
    let(:directory) { 'build/public' }

    it 'keeps siblings of the destination' do
      write_source('build/resources/example.txt', 'sibling')
      site.process
      expect(inventory).to include('build/resources/example.txt', 'de/build/resources/example.txt')
    end
  end

  it 'still localizes links that share the destination name' do
    write_source('link.html', %(---\n---\n<a href="/public/info/">Info</a>))
    site.process
    expect(File.read(File.join(destination, 'de/link.html'))).to include('href="/de/public/info/"')
  end

  context 'with a site URL' do
    let(:options) { { 'url' => 'https://example.org' } }

    it 'localizes absolute links that share the destination name' do
      write_source('link.html', %(---\n---\n<a href="https://example.org/public/info/">Info</a>))
      site.process
      expect(File.read(File.join(destination, 'de/link.html'))).to include('href="https://example.org/de/public/info/"')
    end
  end

  describe 'temporary build state' do
    let(:options) { { 'exclude_from_localization' => ['shared/'] } }

    before { site.prepare }

    it 'excludes the root destination during localized processing' do
      allow(site).to receive(:process_orig) do
        expect(site.dest).to eq(File.join(destination, 'de'))
        expect(Jekyll::EntryFilter.new(site).filter(['public', 'public-assets'])).to eq(['public-assets'])
      end
      Dir.mkdir(destination)
      site.process_language('de')
    end

    it 'restores the destination and exclusions on every successful pass' do
      original = site.exclude.dup
      allow(site).to receive(:process_orig)
      2.times do
        site.process_language('de')
        expect(site.dest).to eq(destination)
        expect(site.exclude).to eq(original)
        expect(site.config['exclude']).to eq(original)
      end
    end

    it 'restores state when processing raises', :aggregate_failures do
      original = site.exclude.dup
      allow(site).to receive(:process_orig).and_raise('build failed')
      expect { site.process_language('de') }.to raise_error(RuntimeError, 'build failed')
      expect(site.dest).to eq(destination)
      expect(site.exclude).to eq(original)
      expect(site.config['exclude']).to eq(original)
    end

    ['../public', '../source-copy/public'].each do |path|
      context "when building outside the source at #{path}" do
        let(:directory) { path }
        let(:options) { {} }

        it 'does not add an exclusion' do
          original = site.exclude.dup
          allow(site).to receive(:process_orig) { expect(site.exclude).to eq(original) }
          site.process_language('de')
        end
      end
    end
  end
end
