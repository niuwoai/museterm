# frozen_string_literal: true

module GuideLanguages
  FILES = { "en" => "help-start.html", "ja" => "help-start-ja.html", "de" => "help-start-de.html" }.freeze
  NAMES = { "en" => "English", "ja" => "日本語", "de" => "Deutsch" }.freeze
  LABELS = {
    "Overview" => ["概要", "Übersicht"], "Pricing" => ["料金", "Preise"],
    "Help" => ["ヘルプ", "Hilfe"], "Try the demo" => ["デモを見る", "Demo starten"],
    "Terms" => ["利用規約", "AGB"], "Privacy" => ["プライバシー", "Datenschutz"],
    "Refunds" => ["返金", "Erstattungen"], "Skip to content" => ["本文へ", "Zum Inhalt"],
    "Manage billing or cancel" => ["請求管理・解約", "Abo verwalten oder kündigen"],
    "Toggle navigation" => ["メニューの開閉", "Menü umschalten"],
    "Main" => ["メイン", "Hauptmenü"], "Footer" => ["フッター", "Fußzeile"],
    "Help center" => ["ヘルプセンター", "Hilfezentrum"],
    "Breadcrumb" => ["パンくずリスト", "Seitenpfad"]
  }.freeze
  module_function

  def label(key, lang)
    return key if lang == "en"
    LABELS.fetch(key).fetch(lang == "ja" ? 0 : 1)
  end

  def switcher(page)
    return "" unless FILES.value?(page)
    links = FILES.map do |lang, file|
      current = page == file ? ' aria-current="page"' : ""
      %Q(<a lang="#{lang}" href="#{file}"#{current}>#{NAMES.fetch(lang)}</a>)
    end
    %Q(<div class="resources languages">#{links.join(" ")}</div>)
  end

  def local_shell(shell, lang)
    translated = shell.sub('<html lang="en">', %Q(<html lang="#{lang}">))
    LABELS.each_key do |key|
      translated.gsub!(">#{key}<", ">#{label(key, lang)}<")
      translated.gsub!(">#{key} <i", ">#{label(key, lang)} <i")
      translated.gsub!(%Q(aria-label="#{key}"), %Q(aria-label="#{label(key, lang)}"))
    end
    translated
  end

  def translated_article(page, group, shell, lang)
    title = CGI.escapeHTML(page.fetch("title"))
    desc = CGI.escapeHTML(page.fetch("description"))
    body = <<~HTML
      <main id="main" class="wrap reading translated"><article>
        #{switcher(page.fetch("url"))}
        <h1>#{title}</h1>
        <p class="abstract">#{desc}</p>
        #{SitePages.render(page, group)}
      </article></main>
    HTML
    SitePages.document(local_shell(shell, lang), title, desc, body)
  end
end
