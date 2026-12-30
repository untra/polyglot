require 'rspec/helper'
require 'tmpdir'

describe 'Translation permalink resolution (#322)' do
  around do |example|
    Dir.mktmpdir do |dir|
      @source = File.realpath(dir)
      Dir.mkdir(File.join(@source, '_posts'))
      example.run
    end
  end

  let(:destination) { File.join(@source, '_site') }
  let(:template) { '/blog/:title' }
  let(:site) do
    config = {
      'source' => @source, 'destination' => destination,
      'languages' => %w[en de], 'default_lang' => 'en',
      'parallel_localization' => false, 'permalink' => template,
      'url' => 'https://example.org', 'quiet' => true
    }
    Jekyll::Site.new(Jekyll.configuration(config))
  end

  def post(slug, metadata)
    path = File.join(@source, '_posts', "2025-01-01-#{slug}.md")
    File.write(path, "---\n#{metadata}\n---\n#{slug}\n\n{% i18n_headers %}")
  end

  def output(path)
    File.join(destination, path)
  end

  describe 'post output' do
    before do
      post('release-8.10-notes', 'lang: en')
      post('release-8.11-notes', '')
      post('release-notes', 'lang: en')
    end

    ['', 'de/'].each do |prefix|
      it "writes dotted slugs as HTML under /#{prefix}" do
        site.process
        path = output("#{prefix}blog/release-8.10-notes")
        expect(Dir.glob("#{path}*")).to eq(["#{path}.html"])
        expect(File.read("#{path}.html")).to include('release-8.10-notes')
        expect(File).not_to exist(path)
      end

      it "preserves untagged and ordinary posts under /#{prefix}" do
        site.process
        %w[release-8.11-notes release-notes].each do |slug|
          expect(File.read(output("#{prefix}blog/#{slug}.html"))).to include(slug)
        end
      end
    end

    { '/blog/:title/' => '/index.html', '/blog/:title:output_ext' => '.html' }.each do |style, suffix|
      context "with #{style}" do
        let(:template) { style }

        it 'preserves the configured output style' do
          site.process
          expect(File).to exist(output("blog/release-8.10-notes#{suffix}"))
        end
      end
    end

    it 'respects an explicit custom extension' do
      post('latest', "lang: en\npermalink: /releases/latest.xml")
      site.process
      expect(File).to exist(output('releases/latest.xml'))
      expect(site.posts.docs.find { |doc| doc.url == '/releases/latest.xml' }.permalink).to eq('/releases/latest.xml')
    end
  end

  describe 'coordination' do
    let(:document) do
      post('release-8.10-notes', 'lang: en')
      site.prepare
      site.read
      site.posts.docs.fetch(0)
    end

    it 'keeps the generated URL out of front matter even after repeated coordination' do
      doc = document
      expect(doc.url).to eq('/blog/release-8.10-notes')
      site.prepare
      site.coordinate_documents([doc])
      expect(doc.data).not_to have_key('permalink')
    end

    it 'lets the Markdown converter determine the output extension' do
      expect(document.output_ext).to eq('.html')
    end

    it 'resolves language-prefixed URLs without page IDs or overwriting blank values' do
      site.prepare
      pages = %w[en de].map do |lang|
        instance_double(Jekyll::Page, data: { 'lang' => lang, 'permalink' => '' }, url: "/#{lang}/about/")
      end
      selected = site.coordinate_documents(pages).fetch(0)
      expect(selected.data['permalink_lang']).to eq('en' => '/about/', 'de' => '/about/')
      expect(pages.map { |page| page.data['permalink'] }).to eq(['', ''])
    end

    it 'keeps generated translation URLs, redirects and headers for a shared page ID' do
      post('release-8.10-notes', "lang: en\npage_id: release")
      post('version-8.10-hinweise', "lang: de\npage_id: release")
      site.process
      data = site.posts.docs.fetch(0).data
      expect(data['permalink_lang']).to eq('en' => '/blog/release-8.10-notes', 'de' => '/blog/version-8.10-hinweise')
      expect(data['available_languages']).to match_array(%w[en de])
      expect(data['missing_languages']).to be_empty
      expect(data['redirect_from']).to eq(['/blog/release-8.10-notes'])
      html = site.posts.docs.fetch(0).output
      expect(html).to include('rel="canonical" href="https://example.org/de/blog/version-8.10-hinweise"')
      expect(html).to include('hreflang="en" href="https://example.org/blog/release-8.10-notes"')
    end

    it 'combines an explicit permalink with a generated translation' do
      post('release', "lang: en\npage_id: release\npermalink: /latest/")
      post('version', "lang: de\npage_id: release")
      site.prepare
      site.read
      data = site.posts.docs.fetch(0).data
      expect(data['permalink']).to eq('/latest/')
      expect(data['permalink_lang']).to eq('en' => '/latest/', 'de' => '/blog/version')
      expect(data['redirect_from']).to eq(['/blog/version'])
    end
  end
end
