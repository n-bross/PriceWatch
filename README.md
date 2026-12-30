<div align="center">

# 🛒 PriceWatch

**Native iOS-Einkaufslisten- & Angebotsvergleichs-App mit Echtzeit-Synchronisation (SwiftUI + Supabase)**

[![Swift](https://img.shields.io/badge/Swift_6-F05138?style=flat-square&logo=swift&logoColor=white)](https://swift.org/)
[![SwiftUI](https://img.shields.io/badge/SwiftUI-007AFF?style=flat-square&logo=apple&logoColor=white)](https://developer.apple.com/xcode/swiftui/)
[![Supabase](https://img.shields.io/badge/Supabase_Realtime-3ECF8E?style=flat-square&logo=supabase&logoColor=white)](https://supabase.com/)
[![PostgreSQL](https://img.shields.io/badge/PostgreSQL_(RLS)-4169E1?style=flat-square&logo=postgresql&logoColor=white)](https://www.postgresql.org/)

</div>

---

## 🎯 Überblick

**PriceWatch** ist eine Einkaufslisten-App im Stil von *AnyList* mit Preisen und Angeboten aus **GSA**. Das Design stammt von der GSA-Webseite.

### ✨ Funktionen

- **Listen:** öffnet direkt die Hauptliste („Wocheneinkauf“ oder die zuletzt gewählte), einen Schritt zurück liegen alle Listen. Dazu Favoriten, zuletzt benutzte und erledigte Artikel, Filter nach Markt, Art und Angebot, Gesamtpreis und Ersparnis. Hinzufügen, Abhaken und Löschen lassen sich ein paar Sekunden lang rückgängig machen.
- **Teilen:** Einladung per Code oder Link, Abgleich in Echtzeit über Supabase.
- **Rezepte:** Import von Webseiten (schema.org) oder aus Text, Zeiten, Bewertung, Notizen, Kochansicht, Zutaten beliebig oft auf die Liste.
- **Wochenplan:** Gerichte pro Tag, Zutaten der Woche auf die Liste.
- **Angebote:** aktuelle und angekündigte Angebote, Suche mit Preisvergleich, Preisverlauf und das nächste erwartete Angebot.
- **Barcode:** Produktnamen von Open Food Facts; eigene Namen merkt sich die App.
- **Erinnerung am Markt**, Farbthemen, hell und dunkel.

Rezepte, Wochenplan, Favoriten und Ersparnis liegen nur auf dem iPhone. GSA kennt Märkte im Umkreis von etwa 50 km um 85567.

---

## 🏗️ Projektstruktur

```text
PriceWatch/
├── PriceWatch/
│   ├── Core/        # GSA-Client, Listen-Speicher (lokal oder Supabase), KitchenStore, Import, Erinnerungen, Theme
│   ├── Models/      # Listen, Artikel, Arten, Preise, Rezepte
│   ├── Features/    # Lists, Recipes, MealPlan, Offers, Scan, Settings, Auth, Shared
│   └── Fonts/       # Geist (OFL)
├── Config/
│   └── Supabase.xcconfig.example    # Vorlage für Build-Konfiguration (URL & Anon-Key)
└── supabase/migrations/
    ├── 0001_init.sql                # Basis-Schema (shopping_lists, list_items) & RLS
    ├── 0002_fix_rls_and_item_price.sql
    ├── 0003_offers.sql              # Angebots-Tabelle, Indizes & Demo-Datensätze
    ├── 0004_harden_rls_and_offer_matching.sql  # RLS-Härtung, nötig vor dem Teilen
    └── 0005_sharing_and_item_details.sql       # Einladungen, Markt, Art und Produkt je Artikel
```

---

## 🚀 Setup & Lokale Entwicklung

### 1. Datenbank in Supabase einrichten

Spiele die SQL-Migrationen der Reihe nach über die Supabase CLI oder den SQL-Editor ein:

```bash
supabase db push
```

*(Alternativ `supabase/migrations/0001_init.sql` bis `0005_sharing_and_item_details.sql` im Supabase SQL-Editor ausführen.)*

### 2. Xcode-Konfiguration anlegen

Kopiere die Beispielkonfiguration und trage deine Supabase-Projektdaten ein (`.xcconfig` ist in `.gitignore` ausgeschlossen):

```bash
cp Config/Supabase.xcconfig.example Config/Supabase.xcconfig
```

```ini
SUPABASE_URL = https:/$()/your-project-ref.supabase.co
SUPABASE_ANON_KEY = your-anon-public-key
```

### 3. Build & Ausführung

Öffne `PriceWatch.xcodeproj` in Xcode (ab iOS 18) oder kompiliere das Projekt über die Kommandozeile:

```bash
xcodebuild -project PriceWatch.xcodeproj -scheme PriceWatch \
  -destination 'platform=iOS Simulator,name=iPhone 16' build
```
