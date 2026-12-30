//
//  GroceryCategory.swift
//  PriceWatch
//
//  Kinds of groceries for grouping and filtering. The keyword table also tells GSA
//  where to search: without it "Tomaten" finds ketchup first.
//

import Foundation

enum GroceryCategory: String, CaseIterable, Identifiable, Codable {
    case obst, gemuese, brot, milch, fleisch, vegan, tiefkuehl, vorrat, backen, fruehstueck, suesses, getraenke, haushalt, drogerie, tier, sonstiges

    var id: String { rawValue }

    var title: String {
        switch self {
        case .obst: "Obst"
        case .gemuese: "Gemüse"
        case .brot: "Brot & Backwaren"
        case .milch: "Milch, Käse & Eier"
        case .fleisch: "Fleisch & Fisch"
        case .vegan: "Vegan & Vegetarisch"
        case .tiefkuehl: "Tiefkühl"
        case .vorrat: "Vorrat & Kochen"
        case .backen: "Würzen & Backen"
        case .fruehstueck: "Frühstück & Kaffee"
        case .suesses: "Süßes & Snacks"
        case .getraenke: "Getränke"
        case .haushalt: "Haushalt"
        case .drogerie: "Drogerie & Baby"
        case .tier: "Tierbedarf"
        case .sonstiges: "Sonstiges"
        }
    }

    var symbol: String {
        switch self {
        case .obst: "applelogo"
        case .gemuese: "carrot.fill"
        case .brot: "birthday.cake.fill"
        case .milch: "mug.fill"
        case .fleisch: "fish.fill"
        case .vegan: "leaf.fill"
        case .tiefkuehl: "snowflake"
        case .vorrat: "takeoutbag.and.cup.and.straw.fill"
        case .backen: "flame.fill"
        case .fruehstueck: "cup.and.saucer.fill"
        case .suesses: "popcorn.fill"
        case .getraenke: "waterbottle.fill"
        case .haushalt: "bubbles.and.sparkles.fill"
        case .drogerie: "cross.case.fill"
        case .tier: "pawprint.fill"
        case .sonstiges: "bag.fill"
        }
    }

    var hue: Double {
        switch self {
        case .obst: 25
        case .gemuese: 140
        case .brot: 70
        case .milch: 240
        case .fleisch: 15
        case .vegan: 150
        case .tiefkuehl: 225
        case .vorrat: 45
        case .backen: 85
        case .fruehstueck: 55
        case .suesses: 340
        case .getraenke: 200
        case .haushalt: 260
        case .drogerie: 310
        case .tier: 100
        case .sonstiges: 280
        }
    }

    /// Category for a GSA slug such as "obst-gemuese.obst".
    init(gsaSlug: String) {
        if gsaSlug == "obst-gemuese.obst" {
            self = .obst
            return
        }
        switch gsaSlug.split(separator: ".").first ?? "" {
        case "obst-gemuese": self = .gemuese
        case "fleisch-wurst-fisch": self = .fleisch
        case "milch-kaese-eier": self = .milch
        case "vegan-vegetarisch": self = .vegan
        case "brot-backwaren": self = .brot
        case "tiefkuehl": self = .tiefkuehl
        case "suesses", "knabbern": self = .suesses
        case "fruehstueck-aufstrich", "kaffee-tee-kakao": self = .fruehstueck
        case "vorrat-kochen": self = .vorrat
        case "wuerzen-backen": self = .backen
        case "alkoholfreie-getraenke", "bier", "wein-sekt", "spirituosen": self = .getraenke
        case "haushalt-reinigung": self = .haushalt
        case "koerperpflege", "kosmetik-parfum", "gesundheit", "baby-kind": self = .drogerie
        case "tierbedarf": self = .tier
        default: self = .sonstiges
        }
    }

    /// Recognises a name. German compounds carry their meaning at the end ("Vollmilch", "Tomatenketchup"),
    /// so the longest keyword ending the last matching word wins.
    static func recognise(_ name: String) -> (category: GroceryCategory, gsaSlug: String?) {
        let words = withoutPurpose(name).folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "de"))
            .lowercased().replacingOccurrences(of: "ß", with: "ss")
            .split { !$0.isLetter }.map(String.init)
        if words.last?.hasPrefix("tomate") == true, words.contains(where: { ["passierte", "gehackte", "stuckige", "geschalte", "getrocknete"].contains($0) }) {
            return (.vorrat, "vorrat-kochen.tomatenprodukte")
        }
        for word in words.reversed() where word.count > 1 {
            var best: (length: Int, slug: String)?
            for length in stride(from: word.count, through: 2, by: -1) {
                let suffix = String(word.suffix(length))
                // Very short words only count on their own ("Ei", not "Bäckerei").
                if length < 4 && length != word.count { break }
                if let slug = keywords[suffix] ?? singular(suffix) {
                    best = (length, slug)
                    break
                }
            }
            if let best { return (GroceryCategory(gsaSlug: best.slug), best.slug) }
        }
        return (.sonstiges, nil)
    }

    /// "Öl zum Braten" is oil, "Zucker für den Teig" is sugar.
    static func withoutPurpose(_ name: String) -> String {
        guard let cut = name.range(of: " (zum|zur|für|nach) ", options: [.regularExpression, .caseInsensitive]), cut.lowerBound > name.startIndex else { return name }
        return String(name[..<cut.lowerBound])
    }

    private static func singular(_ word: String) -> String? {
        for ending in ["en", "er", "n", "s", "e"] where word.count > ending.count + 3 && word.hasSuffix(ending) {
            if let slug = keywords[String(word.dropLast(ending.count))] { return slug }
        }
        return nil
    }

    /// Keywords without umlauts, per GSA category.
    private static let keywords: [String: String] = {
        let table: [String: String] = [
            "obst-gemuese.obst": "apfel banane birne orange mandarine clementine zitrone limette traube erdbeere himbeere heidelbeere blaubeere brombeere kirsche pfirsich nektarine aprikose pflaume zwetschge mango ananas kiwi melone granatapfel avocado feige beeren grapefruit obst rhabarber",
            "obst-gemuese.gemuese": "tomate gurke paprika karotte mohre brokkoli blumenkohl zucchini aubergine spinat lauch porree sellerie kohl wirsing kohlrabi rosenkohl radieschen rettich mais spargel kurbis fenchel ingwer chili peperoni bohnen erbsen gemuse suppengrun suppengemuse rotkohl weisskohl pastinake",
            "obst-gemuese.salat-kraeuter": "salat rucola feldsalat eisbergsalat basilikum petersilie schnittlauch dill koriander minze rosmarin thymian salbei krauter kresse",
            "obst-gemuese.kartoffeln-zwiebeln": "kartoffel susskartoffel zwiebel schalotte knoblauch fruhlingszwiebel lauchzwiebel",
            "obst-gemuese.pilze": "champignon pilze pfifferling austernpilz",
            "fleisch-wurst-fisch.fleisch": "hackfleisch rindfleisch schweinefleisch steak schnitzel gulasch braten filet kotelett rouladen hack fleisch tatar",
            "fleisch-wurst-fisch.gefluegel": "hahnchen huhn pute putenbrust hahnchenbrust hahnchenbrustfilet ente gans putenschnitzel",
            "fleisch-wurst-fisch.wurst-aufschnitt": "wurst salami schinken speck bacon leberwurst mortadella aufschnitt lyoner leberkase pancetta chorizo speckwurfel",
            "fleisch-wurst-fisch.wuerstchen-grillwurst": "wurstchen bratwurst wiener weisswurst grillwurst",
            "fleisch-wurst-fisch.fisch-meeresfruechte": "lachs thunfischsteak forelle garnele shrimps fisch raucherlachs hering matjes scampi",
            "milch-kaese-eier.milch": "milch vollmilch hmilch buttermilch",
            "milch-kaese-eier.joghurt-quark": "joghurt quark skyr jogurt naturjoghurt kefir",
            "milch-kaese-eier.pudding-desserts": "pudding milchreis dessert griessbrei",
            "milch-kaese-eier.kaese": "kase gouda emmentaler mozzarella parmesan feta camembert cheddar edamer bergkase reibekase halloumi ricotta grana hirtenkase",
            "milch-kaese-eier.frischkaese": "frischkase mascarpone philadelphia",
            "milch-kaese-eier.butter-margarine": "butter margarine rama kerrygold markenbutter",
            "milch-kaese-eier.sahne-schmand": "sahne schmand creme fraiche schlagsahne kochsahne sauerrahm",
            "milch-kaese-eier.eier": "ei eier eigelb eiweiss",
            "vegan-vegetarisch.pflanzendrinks": "hafermilch sojamilch mandelmilch haferdrink sojadrink mandeldrink kokosdrink",
            "vegan-vegetarisch.tofu": "tofu raucherertofu",
            "vegan-vegetarisch.fleischersatz": "seitan tempeh vegetarisch",
            "brot-backwaren.brot": "brot vollkornbrot baguette ciabatta bauernbrot",
            "brot-backwaren.broetchen-aufbackware": "brotchen semmel breze brezel aufbackbrotchen",
            "brot-backwaren.toast-wraps": "toast toastbrot wraps tortilla burgerbrotchen buns",
            "brot-backwaren.kuchen-gebaeck": "kuchen croissant torte muffin gebackstuck",
            "brot-backwaren.knaeckebrot-zwieback": "knackebrot zwieback reiswaffeln",
            "tiefkuehl.tiefkuehlpizza": "pizza tiefkuhlpizza",
            "tiefkuehl.eis": "eis speiseeis vanilleeis eiscreme",
            "tiefkuehl.tk-pommes-kartoffeln": "pommes kroketten wedges",
            "tiefkuehl.tk-fisch": "fischstabchen",
            "suesses.schokolade": "schokolade milka",
            "suesses.fruchtgummi-lakritz": "gummibarchen haribo lakritz fruchtgummi",
            "suesses.kekse-waffeln": "keks kekse waffeln butterkeks",
            "suesses.bonbons-kaugummi": "bonbon kaugummi",
            "suesses.schokoriegel": "schokoriegel snickers twix kinderriegel",
            "knabbern.chips": "chips kartoffelchips nachos",
            "knabbern.salzgebaeck-cracker": "salzstangen cracker",
            "knabbern.nuesse-trockenfruechte": "nusse mandeln walnusse cashew cashewkerne erdnusse haselnusse rosinen pistazien studentenfutter datteln",
            "knabbern.popcorn-snacks": "popcorn",
            "fruehstueck-aufstrich.muesli-cornflakes": "musli cornflakes haferflocken granola porridge",
            "fruehstueck-aufstrich.marmelade-honig": "marmelade konfiture honig",
            "fruehstueck-aufstrich.nuss-schokocreme": "nutella erdnussbutter schokocreme erdnussmus mandelmus",
            "kaffee-tee-kakao.kaffeebohnen-gemahlen": "kaffee kaffeebohnen espresso",
            "kaffee-tee-kakao.kaffeekapseln-pads": "kaffeekapseln kaffeepads kapseln",
            "kaffee-tee-kakao.tee": "tee kamillentee krautertee grüntee",
            "kaffee-tee-kakao.kakao-trinkschokolade": "kakao trinkschokolade kaba nesquik",
            "vorrat-kochen.nudeln": "nudeln spaghetti penne pasta fusilli lasagneplatten spatzle tagliatelle makkaroni farfalle",
            "vorrat-kochen.reis-getreide": "reis basmatireis risottoreis couscous bulgur quinoa polenta griess",
            "vorrat-kochen.huelsenfruechte": "linsen kichererbsen kidneybohnen",
            "vorrat-kochen.konserven-gemuese-im-glas": "gewurzgurken oliven kapern sauerkraut dosenmais mais",
            "vorrat-kochen.tomatenprodukte": "tomatenmark passata tomatenpassata dosentomaten schältomaten",
            "vorrat-kochen.fisch-wurstkonserven": "thunfisch sardinen",
            "vorrat-kochen.suppen-eintoepfe": "suppe eintopf",
            "vorrat-kochen.saucen-pesto": "pesto sauce sosse tomatensauce kokosmilch sojasauce currypaste",
            "vorrat-kochen.fixprodukte-bruehe": "bruhe gemusebruhe huhnerbruhe rinderbruhe fond bruhwurfel",
            "wuerzen-backen.oel-essig": "ol olivenol sonnenblumenol rapsol essig balsamico sesamol kokosol",
            "wuerzen-backen.gewuerze-salz": "salz pfeffer paprikapulver curry zimt oregano muskat gewurz kreuzkummel kurkuma currypulver chilipulver muskatnuss lorbeerblatt chiliflocken",
            "wuerzen-backen.ketchup-senf-mayo": "ketchup senf mayonnaise mayo",
            "wuerzen-backen.mehl-zucker": "mehl weizenmehl dinkelmehl zucker puderzucker rohrzucker",
            "wuerzen-backen.backzutaten": "hefe backpulver vanillezucker natron speisestarke starke gelatine paniermehl semmelbrosel schokotropfen kuverture trockenhefe agavendicksaft",
            "alkoholfreie-getraenke.wasser": "wasser mineralwasser sprudel",
            "alkoholfreie-getraenke.cola-limonade": "cola limonade fanta sprite limo pepsi",
            "alkoholfreie-getraenke.spezi-cola-mix": "spezi",
            "alkoholfreie-getraenke.saft-schorle": "saft apfelsaft orangensaft schorle apfelschorle zitronensaft",
            "alkoholfreie-getraenke.eistee": "eistee",
            "alkoholfreie-getraenke.energy-sportgetraenke": "energydrink redbull monster",
            "bier": "bier helles pils weissbier radler",
            "wein-sekt": "wein rotwein weisswein sekt prosecco champagner",
            "spirituosen": "wodka gin rum whisky aperol likor",
            "baby-kind": "windeln feuchttucher babybrei babynahrung",
            "koerperpflege": "shampoo duschgel seife deo zahnpasta zahnburste rasierer sonnencreme handcreme tampons binden spulung bodylotion",
            "gesundheit": "pflaster vitamine tabletten",
            "haushalt-reinigung.waschmittel": "waschmittel persil waschpulver",
            "haushalt-reinigung.geschirrspuelen": "spulmittel spulmaschinentabs geschirrtabs klarspuler",
            "haushalt-reinigung.putzmittel": "putzmittel reiniger glasreiniger badreiniger",
            "haushalt-reinigung.toilettenpapier": "toilettenpapier klopapier",
            "haushalt-reinigung.kuechenrolle-taschentuecher": "kuchenrolle taschentucher servietten zewa",
            "haushalt-reinigung.muellbeutel-folien-backpapier": "mullbeutel alufolie backpapier frischhaltefolie gefrierbeutel",
            "haushalt-reinigung.putzutensilien": "schwamme schwamm",
            "haushalt-reinigung.weichspueler-waeschepflege": "weichspuler",
            "tierbedarf": "katzenfutter hundefutter katzenstreu leckerli",
        ]
        var out: [String: String] = [:]
        for (slug, words) in table {
            for word in words.split(separator: " ") {
                out[String(word).folding(options: .diacriticInsensitive, locale: nil)] = slug
            }
        }
        // Words that stand in two groups: the fresh product is meant unless the name says otherwise.
        out["mais"] = "obst-gemuese.gemuese"
        return out
    }()
}
