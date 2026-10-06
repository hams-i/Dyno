# Dyno

A macOS Dynamic Island–style companion that lives in the notch: Now Playing, clipboard history, a timer, and a counter — with smooth morph animations between the compact island and the expanded panel.

**Open source:** [github.com/hams-i/Dyno](https://github.com/hams-i/Dyno) · **License:** [MIT](./LICENSE)

![Now Playing island](./source/readme-island-media.png)

![Timer island](./source/readme-island-timer.png)

![Counter island](./source/readme-island-counter.png)

---

## Features

- **Now Playing** — artwork, transport controls, ±10s skip, and timeline scrubbing
- **Clipboard** — unlimited persistent history; star items into a separate pinned section at the top; delete individual items with the bottom-right trash button
- **Box** — retain files, folders, images, links, and text with their original names and file previews; drag them to Finder or Desktop later
- **Larger lists** — the bottom-right corner expands Clipboard, Tasks, and Box by 300 px; leaving the tab resets its height
- **Timer & Counter** — dock to the island with play/pause or +1; expand again with the chevron
- **Hide / Show** — centered shrink and reveal animations from Timer/Counter or the menu bar
- **Liquid tabs** — horizontal two-finger swipes between pages; vertical scroll locks its axis through momentum
- **Audible waveform** — follows actual system audio and stops on mute or silence; requires macOS system audio access
- **Notch-locked panel** — stays centered across Spaces; follows Mission Control upward in proportion to its transition
- **Launch at login** and bilingual UI (English / Turkish)

### Now Playing

![Now Playing expanded](./source/readme-now-playing.png)

### Timer

![Timer expanded](./source/readme-timer.png)

### Counter

![Counter expanded](./source/readme-counter.png)

### Clipboard

![Clipboard](./source/readme-clipboard.png)

---

## Requirements

- macOS with a notch (or compatible menu-bar layout)
- Xcode 15+ recommended for building

## Build & run

1. Open `DynoIsland.xcodeproj` in Xcode.
2. Select the **DynoIsland** scheme and **My Mac**.
3. Run (`⌘R`).

Release app into `dist/`:

```sh
./build.sh
```

Output: `dist/Dyno.app`

Package a signed Release copy into `dist/` and onto Desktop:

```sh
./Scripts/package-app.sh
```

Regression checks (isolated temporary storage and private pasteboards):

```sh
./Scripts/check-regressions.sh
```

Debug build from the command line:

```sh
xcodebuild -project DynoIsland.xcodeproj \
  -scheme DynoIsland \
  -configuration Debug \
  -derivedDataPath .build/DerivedData \
  -destination 'platform=macOS' \
  build
open .build/DerivedData/Build/Products/Debug/Dyno.app
```

Rebuild the MediaRemote Adapter vendor package if needed:

```sh
./Scripts/bootstrap-mediaremote.sh
```

## Technical note

macOS 15.4+ blocks direct MediaRemote access from third-party apps (`Operation not permitted`). Dyno reads Now Playing through [mediaremote-adapter](https://github.com/ungive/mediaremote-adapter) via a `/usr/bin/perl` helper. Suitable for personal/local use; not Mac App Store–ready.

Quit from the Dyno menu bar icon when you’re done.

---

# Dyno (Türkçe)

Mac çentiğinde yaşayan Dynamic Island tarzı bir yardımcı: Şimdi Çalıyor, pano geçmişi, zamanlayıcı ve sayaç. Ada ile geniş panel arasında yumuşak morph animasyonları vardır.

**Açık kaynak:** [github.com/hams-i/Dyno](https://github.com/hams-i/Dyno) · **Lisans:** [MIT](./LICENSE)

![Adada Şimdi Çalıyor](./source/readme-island-media.png)

![Adada Zamanlayıcı](./source/readme-island-timer.png)

![Adada Sayaç](./source/readme-island-counter.png)

---

## Özellikler

- **Şimdi Çalıyor** — kapak, oynatma kontrolleri, ±10 sn ve zaman çizelgesi
- **Pano** — sınırsız kalıcı geçmiş; yıldızlanan öğeler en üstteki Sabitlenenler bölümünde; kartın sağ altındaki çöp kutusu tek öğeyi siler
- **Box** — özgün isim ve dosya önizlemesiyle dosya, klasör, görsel, bağlantı ve metin tutucu; sonra Finder’a veya masaüstüne sürükle
- **Büyük listeler** — Pano, Görevler ve Box sağ alt köşeden 300 px büyür; sekme değişiminde sıfırlanır
- **Zamanlayıcı & Sayaç** — yukarı ok ile adaya sabitle; play/pause veya +1; aşağı ok ile yeniden genişlet
- **Gizle / Göster** — Zamanlayıcı/Sayaç veya menüden, merkeze küçülme ve yeniden büyüme animasyonu
- **Liquid sekmeler** — yatay iki parmak hareketiyle sayfa kaydırma; dikey scroll boyunca eksen kilidi
- **Ses dalgası** — gerçek sistem sesiyle hareket eder; mute ve sessizlikte durur, macOS sistem sesi izni gerekir
- **Çentiğe kilitli panel** — Spaces geçişlerinde merkezde kalır; Mission Control ile orantılı yukarı kayar
- **Sistem açılışında başlat** ve iki dilli arayüz (Türkçe / İngilizce)

### Şimdi Çalıyor

![Şimdi Çalıyor geniş](./source/readme-now-playing.png)

### Zamanlayıcı

![Zamanlayıcı geniş](./source/readme-timer.png)

### Sayaç

![Sayaç geniş](./source/readme-counter.png)

### Pano

![Pano](./source/readme-clipboard.png)

---

## Gereksinimler

- Çentikli (veya uyumlu menü çubuğu düzenine sahip) macOS
- Derleme için Xcode 15+ önerilir

## Derleme ve çalıştırma

1. `DynoIsland.xcodeproj` dosyasını Xcode ile açın.
2. **DynoIsland** şemasını ve **My Mac** hedefini seçin.
3. Run (`⌘R`).

Release çıktısı `dist/` altına:

```sh
./build.sh
```

Çıktı: `dist/Dyno.app`

Komut satırından Debug:

```sh
xcodebuild -project DynoIsland.xcodeproj \
  -scheme DynoIsland \
  -configuration Debug \
  -derivedDataPath .build/DerivedData \
  -destination 'platform=macOS' \
  build
open .build/DerivedData/Build/Products/Debug/Dyno.app
```

MediaRemote Adapter paketini yenilemek için:

```sh
./Scripts/bootstrap-mediaremote.sh
```

## Teknik not

macOS 15.4+ üçüncü parti uygulamaların MediaRemote private API’sine doğrudan erişimini engeller (`Operation not permitted`). Dyno, “Şimdi Çalıyor” bilgisini [mediaremote-adapter](https://github.com/ungive/mediaremote-adapter) üzerinden `/usr/bin/perl` yardımcı süreciyle okur. Kişisel/yerel kullanım için uygundur; Mac App Store dağıtımına uygun değildir.

İşiniz bitince menü çubuğundaki Dyno ikonundan **Çıkış Yap** ile kapatabilirsiniz.
