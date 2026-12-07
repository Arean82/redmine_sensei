# frozen_string_literal: true

require 'yaml'

module RedmineSensei
  # Tells a translator what en.yml gives them and what a locale still misses.
  # Compares against the English file directly, so it works before Redmine has
  # loaded the candidate locale.
  class LocaleReport
    LOCALE_DIR = File.expand_path('../../config/locales', __dir__)

    def initialize(locale_dir: LOCALE_DIR)
      @locale_dir = locale_dir
    end

    def english
      @english ||= flatten(YAML.load_file(File.join(@locale_dir, 'en.yml'))['en'])
    end

    def keys
      english.keys.sort
    end

    def locales_with_files
      Dir[File.join(@locale_dir, '*.yml')]
        .map { |path| File.basename(path, '.yml') }
        .reject { |locale| locale == 'en' }
        .sort
    end

    def missing(locale)
      translated = flatten(load_locale(locale))
      keys.reject { |key| translated.key?(key) }
    end

    def complete?(locale)
      missing(locale).empty?
    end

    private

    def load_locale(locale)
      path = File.join(@locale_dir, "#{locale}.yml")
      return {} unless File.file?(path)

      data = YAML.load_file(path)
      data.is_a?(Hash) && data[locale].is_a?(Hash) ? data[locale] : {}
    end

    def flatten(hash, prefix = nil)
      hash.each_with_object({}) do |(key, value), memo|
        full = prefix ? "#{prefix}.#{key}" : key.to_s
        if value.is_a?(Hash)
          memo.merge!(flatten(value, full))
        else
          memo[full] = value
        end
      end
    end
  end
end
