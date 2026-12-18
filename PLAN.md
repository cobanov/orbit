# orbit — plan

App Store'daki ücretsiz GLB görüntüleyicilerin hepsi eski ve özensiz. orbit bir dosyayı açar, modeli güzel gösterir,
riglenmişse animasyonlarını oynatır. Başka bir şey yapmaz. Sadelik bucketmark ve checkmark'taki gibi ürünün kendisi.

## Kararlar

- **Platform:** iPhone ve iPad, iOS 26+. SwiftUI kabuk, SceneKit görüntü, glTF yükleme GLTFKit2 (MIT).
  RealityKit'in yerleşik glTF desteği yok; GLTFKit2'nin SceneKit köprüsü iskelet, morph ve animasyonda en olgun yol.
- **Ad:** orbit (`dev.cobanov.orbit`). Mağaza adı "orbit: GLB & glTF Viewer".
- **Ücretsiz, hesapsız, reklamsız, izlemesiz.** Dosya cihazdan çıkmaz.
- **Görünüm:** ailenin dili: gruplu gri sayfa, büyük kalın başlık, inset kartlar, tek vurgu rengi (Orbit Orange
  `#C2410C`, beyazda 5.2:1). Açık tema varsayılan, koyu tema Ayarlar'da. Görüntüleyicide yüzen kontroller Liquid Glass.

## v1 (şimdi)

1. **Aç:** Dosyalar'dan seçici; Mail, AirDrop, Telegram ve her paylaşım sayfasından "orbit ile aç". `.glb` ve
   gömülü kaynaklı `.gltf`.
2. **Ana ekran:** "Open Model" düğmesi, son açılanlar (küçük resim, ad, boyut, tarih; kaydırıp sil), bir örnek model
   (Fox, animasyonlu). Açılan dosya uygulamanın kendi kütüphanesine kopyalanır, tekrar açınca hazır.
3. **Görüntüleyici:** model ortalanır ve kadraja oturur; tek parmak döndür, iki parmak kaydır, sıkıştır yakınlaştır,
   çift dokun sıfırla, ataletli. Stüdyo ışığı (prosedürel HDR ortam), yere yumuşak gölge, HDR ton eşleme.
4. **Animasyon:** model animasyonluysa altta çubuk: oynat/duraklat, klip seçimi, zaman çubuğu (sürükleyerek sar),
   hız (0.5×, 1×, 2×), döngü. İlk klip kendiliğinden oynar.
5. **Menü (…):** Reset View, Auto-Rotate, Wireframe, Show Skeleton (riglenmişse), Snapshot (görüntüyü paylaş),
   Share File.
6. **Bilgi:** dosya boyutu ve biçimi, üretici, mesh, üçgen, köşe, malzeme, doku sayısı, boyutlar (m/cm),
   klipler ve süreleri, iskelet ve kemik sayısı, kullanılan uzantılar.
7. **Ayarlar:** Dark Theme, son açılanları temizle, lisanslar.

## v1.1 (sonra)

- [x] Draco sıkıştırmalı GLB ve glTF dosyaları, bağımsız DRC ağları ve nokta bulutları (1.1.5).
- AR: modeli odaya koy (ARKit + aynı sahne).
- Dosyalar'da Quick Look önizlemesi (uzantı).
- Sketchfab'ın `.zip` glTF paketleri (gltf + bin + dokular).

## Bilerek yok

Düzenleme, dönüştürme ve dışa aktarma, hesap ve bulut, model mağazası, uygulama içi satın alma, reklam, analitik.
