import KolayKit

/// The scenes in wallpaper.html, in the order the panel shows them.
struct Theme: Identifiable {
    let id: String
    let name: String

    init(_ id: String, _ en: String, _ tr: String) {
        self.id = id
        name = L(en, tr)
    }

    static var light: [Theme] { [
        Theme("sakura", "Sakura", "Sakura"), Theme("safak", "Dawn Balloons", "Şafak Balonları"),
        Theme("limon", "Lemon House", "Limonluk"), Theme("kraft", "Kraft Paper", "Kraft Kâğıdı"),
        Theme("zeytin", "Olive Grove", "Zeytinlik"), Theme("bambu", "Bamboo Garden", "Bambu Bahçesi"),
        Theme("gelincik", "Poppy Field", "Gelincik Tarlası"), Theme("cini", "Iznik Tiles", "İznik Çinisi"),
        Theme("mimar", "Blueprint", "Mimar Paftası"), Theme("lavanta", "Lavender Field", "Lavanta Tarlası"),
        Theme("mermer", "Marble", "Mermer"), Theme("dalga", "Great Wave", "Büyük Dalga"),
    ] }
    static var dark: [Theme] { [
        Theme("takimyildiz", "Constellations", "Takımyıldız"), Theme("uzay", "Space", "Uzay"),
        Theme("mor", "Purple Sky", "Mor Gök"), Theme("gravur", "Engraving", "Gravür"),
        Theme("kutup", "Northern Lights", "Kutup Işığı"), Theme("derin", "Deep Sea", "Derin Deniz"),
        Theme("yagmur", "Rainy Night", "Yağmurlu Gece"), Theme("kar", "Snow Forest", "Kar Ormanı"),
        Theme("bocek", "Fireflies", "Ateş Böcekleri"), Theme("neon", "Neon Sunset", "Neon Gün Batımı"),
        Theme("col", "Desert Night", "Çöl Gecesi"), Theme("fosfor", "Phosphor Terminal", "Fosfor Terminal"),
    ] }
    static var system: Theme { Theme("sistem", "System", "Sistem") }
}
