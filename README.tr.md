# Macdows Commander

macOS için Windows Commander ruhunda, iki panelli yerel dosya yöneticisi. Swift ve AppKit ile yazıldı; klavyeyle çalışır, FTP, SSH, editörler, belge önizleme ve katmanlı fotoğraf editörü içindedir.

[English](README.md) · **Türkçe**

**[⬇ Mac için indir (DMG, 13.9 MB)](https://github.com/aynikola/macdows-commander/releases/latest/download/Macdows-Commander-1.5.6.dmg)** · macOS 13+, Apple Silicon ve Intel · [tüm sürümler](https://github.com/aynikola/macdows-commander/releases) · **[📖 Videolu yardım](https://aynikola.github.io/macdows-commander/help/tr/)**

![Macdows Commander: dosya panelleri, terminal, kod editörü ve resim aracı](docs/images/hero.jpg)

## Özellikler

### Klavyeyle çalışan iki panel

- `Ins` veya `Boşluk` işaretler, `Shift`+tık aralık işaretler, `Ctrl+A` hepsini işaretler
- `F5` kopyalar, `F6` taşır, `F7` klasör, `Shift+F7` metin, HTML veya Markdown dosyası açar, `F8` siler
- Var olan dosyanın üzerine sormadan yazılmaz; kopyayı yeniden adlandırabilirsiniz
- Ada yavaşça ikinci kez tıklayınca yerinde yeniden adlandırılır
- Başka bir program klasörü değiştirince paneller kendiliğinden yenilenir
- Finder'ın renkli etiketleri adın yanında nokta olarak görünür
- Paneller arasındaki çubuğu sürükleyerek boyutlandırın; uygulama kapandığınız klasörlerde açılır
- `F2` aynı klasörü diğer panelde açar, alttaki yol kutusuna yol yapıştırıp Enter ile gidilir
- `⌘1`, `⌘2`, `⌘3` ada, boyuta ve tarihe göre sıralar; `⌘4` en yeniyi üste alır, klasör ve dosya karışık
- `F3` metin, HTML, Markdown, resim, PDF, video, ses ve Pages, Word, Excel, PowerPoint dosyalarını önizler
- `⌘P` baktığınız şeyi yazdırır
- Finder'dan dosya sürükleyip bırakabilir, Finder'a sürükleyebilirsiniz
- Ad ve içerik araması, zip ve tar arşivlerine girme, favori klasörler
- `F11` Mac'in paylaşım menüsünü açar, `⌥F2` iki dosyayı karşılaştırır
- `Ctrl+Q` boyut ve bilgiyi diğer panelde gösterir, imleci takip eder; `⌥F3` imleçteki dosyayı orada önizler, listede okla gezdikçe değişir
- `F12` diğer panelde yapay zekâ sohbeti açar; `Shift+F12` klasörü Finder'da gösterir

![Dosya işaretleme, boyut ve bilgi, imleci takip eden önizleme](docs/gifs/tr-panels.gif)

### Windows Commander komutları

- **Çoklu ad değiştirme** (`Ctrl+M`): `foto_[C]_[Y]-[M]-[D]` gibi kalıplar, bul-değiştir (düzenli ifade de) ve büyük-küçük harf; yeni adlar yazarken görünür
- **Klasör eşitleme** (`Ctrl+Shift+S`): iki paneldeki klasörleri, bu Mac'te veya sunucuda, karşılaştırır; eksik ve yeni olanları kopyalar, hiçbir şey silmez
- **Kalıpla işaretleme** `Num +`, kaldırma `Num -`, ters çevirme `Num *`; işaretli adları veya tam yolları `Ctrl+C` ve `Ctrl+Shift+C` ile kopyalama
- Her panelde **klasör sekmeleri**: `Ctrl+T`, `Ctrl+W`, `Ctrl+Tab`
- **Öznitelik değiştirme**: izinler (FTP ve SSH'de de) ve dosya tarihi
- Büyük dosyayı numaralı parçalara ve bir `.crc` dosyasına **bölme**, CRC kontrolüyle yeniden **birleştirme**

| Çoklu ad değiştirme | Klasör eşitleme |
|---|---|
| ![Yazarken görünen yeni adlarla çoklu ad değiştirme](docs/gifs/tr-multi-rename.gif) | ![İki klasör karşılaştırılıyor, kopyalanacaklar okla gösteriliyor](docs/gifs/tr-sync.gif) |

Diğer klipler **[yardımda](https://aynikola.github.io/macdows-commander/help/tr/)**.

### Sunucular

Site Yöneticisi'nde (`⌘K`) kayıtlı bağlantılarla FTP, FTPS ve SFTP; şifreler Anahtar Zinciri'nde tutulur. SSH terminalleri ayrı bir listedir: `⌥F10` seçtiğiniz bağlantıyı kendi terminal penceresinde hemen bağlar, birden çok pencere Macdows penceresinin yanına dizilir ve sonra serbestçe taşınır, boyutlandırılır. SSH bağlantısı şifre, `.pem` anahtar, başka bir bağlantı üzerinden giriş ya da `ssh -p 2222 root@sunucu` gibi doğrudan bir komutla kurulur; aynı listeden ya da *Dosya → SSH Bağlantıları* (`⌘⇧K`) ile eklenir.

![Kayıtlı sunucular, biri ara sunucu üzerinden](docs/images/servers.jpg)

### Kod editörü (F4)

HTML, CSS, JavaScript ve PHP renklendirmesi; sözdizimi hataları kendi satırında gösterilir. Bul ve değiştir, satıra git, satır çoğalt ve sil, Farklı kaydet. Kodlama ve satır sonları olduğu gibi korunur.

![PHP hatasını satırında gösteren kod editörü](docs/images/code-editor.jpg)

### Word ve Excel dosyaları (F4)

Word dosyasında (.docx, .doc, .rtf, .odt) `F4` metni, kalın yazıyı, listeleri ve tabloları yazı editöründe yeni belge olarak açar; .docx veya HTML olarak kaydedilir. .xlsx dosyasında `F4` küçük bir tablo editörü açar: ilk sayfanın değerleri ve formülleri (`=SUM(A1:A5)`, `+ - * /`, AVERAGE, MIN, MAX, COUNT), satır ve sütun ekleme/silme, .xlsx veya CSV olarak kaydetme. Renkler, grafikler ve diğer sayfalar korunmaz; bu yüzden ilk kayıtta sorar.

### Yazı editörü (F10, ⌥F4)

HTML veya Markdown'u doğrudan sayfanın üstüne yazarsınız, kaynak bir tuş uzaktadır. Sayfanın yanındaki canlı önizleme belgenin kaydedilince nasıl görüneceğini gösterir; resim düğmesi belgenin klasöründen, Finder'dan ya da internet adresiyle resim seçmek için küçük bir dosya yöneticisi açar. Araç çubuğu imlecin bulunduğu biçimi gösterir, tablolara satır ve sütun eklenip silinir. Yapıştırılan metinde yalnızca düğmelerle yapılabilenler kalır; diğer etiket, öznitelik ve betikler silinir.

**Farklı Kaydet** belgeyi dönüştürür: HTML, Markdown, PDF, Word (.docx) veya Pages. PDF, Word ve Pages birer kopyadır; yazdığınız belge olduğu gibi kalır. Pages'e kaydetmek için Pages uygulaması gerekir; macOS onu kontrol etmek için bir kez izin sorar. `⌘P` yazdırır.

| | |
|---|---|
| ![Yazı editörü](docs/images/writer.jpg) | ![Yazı editöründe renkli kutular](docs/images/writer-boxes.jpg) |

### Görüntüleyici ve resim aracı (F3)

Resimler gerçek boyutunda açılır; PSD ve HEIC de. `Enter` hepsini küçük resim olarak gösterir (boyutu ayarlanır) ve geri döner; bir düğme resmi pencereye sığdırır ya da %100 gösterir. Kırpma, resim ve tuval boyutu, döndürme, çevirme, renkli ve gölgeli yazı. Farklı Kaydet PNG, JPG, WebP veya GIF'e dönüştürür. PDF sayfaları da açılır ve resim olarak kaydedilir. HTML ve Markdown dosyaları sayfa veya kaynak olarak görünür; içlerindeki betikler çalışmaz.

| | |
|---|---|
| ![Gölgeli yazı ekleme](docs/images/image-text.jpg) | ![Resim kırpma](docs/images/image-crop.jpg) |

![Sayfa olarak gösterilen Markdown](docs/images/markdown-preview.jpg)

### Macdows Photo Magic

Resim önizlemesindeki **✨ Macdows Photo Magic** düğmesi katmanlı bir editör açar:

- Gizlenen, sıralanan, saydamlaştırılan, taşınan ve boyutlandırılan katmanlar; fotoğrafın üstüne şeffaf PNG
- Özneyi arka planından dekupe etme (macOS 14 veya üstü)
- Serbest veya oranlı kırpma (1:1, 4:3, 3:2, 16:9, 9:16…) ve yeniden boyutlandırma
- İstediğiniz yazı tipi ve renkte, konturlu ve gölgeli yazı
- Silgi, fırça, sihirli silgi, dikdörtgen, elips ve kement seçimi, renk seçici
- PNG, JPG, WebP veya GIF olarak dışa aktarma ve yazdırma

### Belgeler ve video

`F3` Pages, Word, Excel, PowerPoint, Numbers, Keynote ve OpenDocument dosyalarını Mac'in Quick Look'uyla açar. Word belgeleri görüntüleyiciden yazdırılır; tablolar, sunumlar ve Pages belgeleri kendi uygulamasından.

Videonun altından, seçtiğiniz saniyeden başlayan döngülü **GIF** yapın, o anın **ekran görüntüsünü** alın ya da bir klasöre **her saniyeden bir görüntü** yazdırın.

### Yapay zekâ yardımı (F12 ve Write'ta)

Diğer panelde bir yapay zekâyla sohbet edin ya da yazarken yardım alın: yazım düzeltme, iyileştirme, kısaltma, çeviri, devam ettirme. Ücretsiz seçenekler: Google Gemini, Groq, Cerebras, Mistral, GitHub Models ve OpenRouter'ın ücretsiz modelleri; hepsi ücretsiz bir anahtarla. Grok (xAI), Claude ve OpenAI uyumlu her sunucu da çalışır. Siz istemeden hiçbir şey gönderilmez; anahtarlar Anahtar Zinciri'nde kalır.

![İmleçteki dosya hakkında tablo olarak biçimlenen yapay zekâ cevabı](docs/gifs/tr-ai-chat.gif)

### Dosya karşılaştırma

İki dosya yan yana ve hizalı; değişen, eklenen ve silinen satırlar renkli. Her tarafta boyut ve tarih yazar, hangi dosyanın daha yeni olduğu görünür.

![Bir dosyanın iki sürümü karşılaştırılıyor](docs/images/compare.jpg)

### Terminal

Panellerin altında terminal ve Git düğmeleri. Sadece bakan komutlar hemen çalışır, değişiklik yapanlar Enter'a basmanızı bekler.

![Git düğmeli terminal](docs/images/terminal-git.jpg)

### Temalar

Görünüm menüsünden Varsayılan koyu, Açık, Krem ve Klasik; font ve boyut seçimi de orada.

| | |
|---|---|
| ![Varsayılan koyu tema](docs/images/theme-default-dark.jpg) | ![Açık tema](docs/images/theme-light.jpg) |
| ![Krem tema](docs/images/theme-cream.jpg) | ![Klasik tema](docs/images/theme-windows-commander.jpg) |

Tüm kısayollar ve kılavuz için uygulamada `⌥F1`'e basın; Türkçe ve İngilizce vardır.

## İndirme

[DMG'yi indirin](https://github.com/aynikola/macdows-commander/releases/latest/download/Macdows-Commander-1.5.6.dmg), açın ve **Macdows Commander**'ı yanındaki **Applications** (Uygulamalar) klasörünün üstüne sürükleyin. macOS 13 veya üstündeki Apple Silicon ve Intel Mac'lerde çalışır. Uygulamanın zip'i de [Releases](https://github.com/aynikola/macdows-commander/releases/latest) sayfasında.

Uygulama henüz bir Apple geliştirici hesabıyla imzalı değil, bu yüzden macOS ilk açılışta bir kez sorar:

- **macOS 14 ve öncesi:** Uygulamaya sağ tıklayıp **Aç** deyin, sonra yine **Aç**'a basın.
- **macOS 15:** Açmayı deneyin, uyarıyı kapatın, sonra **Sistem Ayarları → Gizlilik ve Güvenlik**'in en altındaki **Yine de Aç**'a basın.

## Derleme

macOS 13 veya üstü ve Swift araçları gerekir.

```bash
scripts/build-app.sh
open "build/Macdows Commander.app"
```

`scripts/package.sh` uygulamayı derleyip paylaşmak için `build/` içine bir DMG ve bir zip koyar. DMG'deki Applications okunu gösteren pencere için `pip install dmgbuild` gerekir; o yoksa DMG düz olur.

F tuşları Mac'inizde parlaklık veya sesi değiştiriyorsa `Fn` ile basın ya da Sistem Ayarları'ndan standart işlev tuşlarını açın.

## Test

```bash
swift test
```

`MC_TEST_DIR` tanımlı değilse gerçek sunucu testleri atlanır. Ayrıntı için `scripts/test-servers.sh`.

## Kullanılanlar

Terminal için [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm), WebP kaydetmek için [libwebp](https://github.com/SDWebImage/libwebp-Xcode). Lisansları uygulamada Yardım → Açık Kaynak Lisansları altında.

Ekran görüntülerinde örnek bir klasör ve uydurma sunucular kullanıldı. Fotoğraf: simon, [Pink mountain sunset](https://commons.wikimedia.org/wiki/File:Altm%C3%BCnster_-_Pink_mountain_sunset.jpg), CC0.

## Lisans

[MIT](LICENSE)
