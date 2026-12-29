/// What invented people are made of. A star stands before what's an ordinary word too. Wide on purpose: the names of
/// many places, short ones, ones of two parts, with accents and hyphens, and some in letters of their own.
enum People {
    /// Where a name is from, given names, family names; `<` where the family name stands first.
    static let names: [(given: [String], family: [String], isFamilyFirst: Bool)] = """
        *Will *Grace *Rose *Mark *Faith *Hope *Bill *Art *Dawn *Joy *Pat *Penny *Rob *Jack *Olive *Ivy *Daisy *Frank *Miles *Chase *Summer|*Field *Banks *Price *Marsh *Page *Cook *Booker *Day *Long *Rich *Wood *Hill *Church *Bell *Sharp *Bird *Stone *Winter *Best
        *April *May *June *August *Paris *Georgia *Chelsea *Jordan *Austin *Florence *Sydney *Victoria|*London *York *Lincoln *Washington *Lancaster *Boston *Kent *France *Holland *English
        Hettie Thomas Alice Edmund Winifred Cecily Rupert Beatrix Clive Maud Barnaby Philippa Jo Al Bo Ed|Marlowe Hargreaves Pemberton Ashdown Whitlock Baxter Fairweather Thistlewood Ainsworth Jones Smith Smythe-Browne
        Siobhán Aoife Pádraig Niamh Cillian Órla Eoin Gráinne|O'Brien Ó Súilleabháin MacAuliffe Ní Dhomhnaill Fitzgerald Byrne
        Angharad Geraint Llŷr Myfanwy Rhodri Siân|Llewellyn ap Rhys Pritchard Gwynne Cadwaladr
        Mary Ann|John Paul|Anna-Lena|Jean-Luc|Marie-Claire|Lee Ann;Van der Berg|de la Cruz|von Alten|St. James|Oyelaran-Smith|Le Goff|D'Angelo
        Björn Åse Søren Linnéa Ragnhild Øyvind Astrid Pål|Lindqvist Sørensen Ångström Bjørnstad Håkansson Kjær
        Jürgen Käthe Lars Mareike Götz Ute Wolfgang|Müller Weiß Schröder Köhler Baumgärtner Vogt Kurz
        Zoë Maëlle Étienne Aurélie Thibault Clémence Loïc|Lefèvre Béranger Dubois Châtelain N'Diaye Rousseau
        José Íñigo Begoña Ximena Joaquín Inés Santiago Lucía|García Muñoz Ibáñez Quiñones Echeverría Peña Vega
        João Inês Conceição Tiago Luísa Vasco|Gonçalves Magalhães Araújo Nóbrega Assunção
        Giulia Niccolò Ottavia Piero Fiammetta|Esposito Bianchi De Luca Zanetti Lo Presti
        Zbigniew Małgorzata Łukasz Agnieszka Kasia Paweł|Kowalczyk Wiśniewska Błaszczyk Żak Szczepański
        Dušan Jiří Šárka Božena Tomáš Renata|Novotná Růžička Čapek Svoboda Hrabal
        Andrei Ioana Răzvan Ștefania Ilinca|Popescu Țăranu Ionescu Drăgulescu
        László Zsófia Gergő Ilona Ágnes|Szabó Kővári Nagy Tóth Erdős
        Dmitri Oksana Yevgenia Bohdan Lyudmila Taras|Petrov Kovalenko Shevchuk Ivanova Tkachenko
        Дмитрий Оксана Людмила Григорий|Волков Шевчук Ковальчук Соколова
        Eleni Stavros Kyriaki Ελένη Γιώργος|Papadopoulou Θεοδωράκης Angelopoulos Kazantzakis
        Emre Gülşen İlker Çağla Oğuz|Yılmaz Öztürk Şahin Kılıç Demir
        Yusuf Layla Abdulrahman Noor Fatima Khadija Omar|Haddad al-Masri bin Rashid El-Sayed Khoury Abu Bakr
        Yael Avi Shoshana Ehud Tamar|Ben-Ami Goldfarb Katz Levi Shapira
        Shirin Dariush Parisa Behrouz Mina|Tehrani Farrokhzad Rostami Ghorbani
        Priya Arjun Lakshmi Venkatesh Anjali Ravi Dev|Raman Iyer Chattopadhyay Singh Kaur Patel Rao
        Nkechi Osei Amara Chukwuemeka Temitope Kwame Ngozi|Okonkwo Adeyemi Mensah Nwachukwu Boateng Ó
        Thandiwe Sipho Tendai Wanjiru Tesfaye|Dlamini Mwangi Moyo Bekele Nkosi
        Leilani Kahu Tāne Mere Sione|Kahananui Te Rangi Fa'asavalu Tuilagi Parata
        Mei Wei Xiuying Jun Li|<Wang Zhang Ng Xu Li Ouyang
        芳 伟 秀英|<王 张 欧阳
        Haruto Sakura Kenji Yūko Aiko|<Watanabe Itō Ōno Suzuki Fujimoto
        Min-jun Seo-yeon Ji-ho Hye-jin|<Kim Park Choi Nam O
        Thảo Minh Hương Tuấn Ánh|<Nguyễn Trần Đặng Lê
        Budi Siti Wayan Ratna|Santoso Wijayakusuma Hartono Putri
        """.split(separator: "\n").map { line in
            let isPhrases = line.contains(";"), halves = line.split(separator: isPhrases ? ";" : "|").map(String.init)
            let isFirst = halves[1].hasPrefix("<")
            func names(_ text: String) -> [String] { isPhrases ? text.split(separator: "|").map(String.init) : joined(text.drop { $0 == "<" }.split(separator: " ").map(String.init)) }
            return (names(halves[0]), names(halves[1]), isFirst)
        }

    /// A small word before a family name belongs to it: "De Luca", "ap Rhys".
    private static func joined(_ words: [String]) -> [String] {
        let small: Set<String> = ["ap", "Ó", "Ní", "De", "Lo", "bin", "Abu", "Te"]
        var all: [String] = [], before = ""
        for word in words {
            if small.contains(word), word != words.last { before = word + " " } else { all.append(before + word); before = "" }
        }
        return all
    }

    /// What somebody calls their own: with "my" or, as a name is, without.
    static let roles = """
        my sister|my brother|my husband|my wife|my partner|my son|my daughter|my mother|my father|Mum|Dad|Mom|Nana|Grandpa|my aunt|my uncle|my niece|my nephew|my stepson|my mother-in-law|my late husband|my ex-wife|\
        my foster daughter|my twin|Papa|my abuela|Oma|my nan|my girlfriend|my fiancé
        """.split(separator: "|").map(String.init)
    static let others = "my neighbour|my boss|my flatmate|my friend|my colleague|my landlady|my carer|my doctor|my goddaughter|my teammate".split(separator: "|").map(String.init)

    /// Country, code, streets, towns with region and a postcode's shape, a phone number's shape: # is a digit, @ a letter.
    struct Land: Sendable { var country: String, code: String, streets: [String], towns: [[String]], phone: String }
    static let places: [Land] = """
        United States/US/# Harrow Lane,## Pilgrim St,#### Wolvercote Avenue Apt #,## E Kestrel Blvd,P.O. Box ###/Tacoma:WA:984##,Duluth:MN:558##,Paris:Texas:75460,Santa Fe:New Mexico:875##,Mobile:AL:366##/(4##) 555-01##
        United Kingdom/GB/## Harrow Lane,Flat #\\, ## Station Road,The Old Forge\\, Mill Lane,##a Gower Terrace/Wrexham:Clwyd:LL1# #@@,Leeds:West Yorkshire:LS# #@@,Bath:Somerset:BA1 #@@,Kings Lynn:Norfolk:PE30 #@@/07700 900###
        Canada/CA/## Rue Sainte-Anne,#### Birchmount Rd,Unit #\\, ## Lakeshore Drive/Trois-Rivières:Québec:G9A #@#,Moncton:NB:E1C #@#,Regina:Saskatchewan:S4P #@#/(6##) 555-01##
        Ireland/IE/## Shandon Street,Rose Cottage\\, Ballyhale/Cork:Co. Cork:T12 @@##,Ennis:Clare:V95 @##@/+353 87 ### ####
        Australia/AU/## Wattle Grove,#~## Ocean Pde/Ballarat:VIC:33##,Orange:NSW:2800/0491 570 ###
        Germany/DE/Lindenstraße ##,Am Kirchhof #,Königsallee ###/Görlitz:Sachsen:028##,Köln:Nordrhein-Westfalen:506##,Essen:NRW:451##/+49 151 ########
        France/FR/## rue des Églantiers,# bis avenue Foch/Angoulême:Charente:160##,Nîmes:Gard:300##/06 ## ## ## ##
        Spain/ES/Calle del Olmo ##\\, 3º B,Avda. de la Constitución #/Logroño:La Rioja:260##,Cádiz:Andalucía:110##/+34 6## ### ###
        Netherlands/NL/Prinsengracht ###,Dorpsstraat ##/Den Bosch:Noord-Brabant:52## @@,Zwolle:Overijssel:80## @@/06-########
        Sweden/SE/Storgatan ##,Björkvägen #/Växjö:Kronoberg:352 ##,Umeå:Västerbotten:903 ##/070-### ## ##
        Poland/PL/ul. Długa ##~#,ul. Żeromskiego #/Łódź:Łódzkie:90-###,Rzeszów:Podkarpackie:35-###/+48 6## ### ###
        India/IN/##\\, 4th Cross\\, Indiranagar,Flat ###\\, Lotus Residency/Mysuru:Karnataka:5700##,Kochi:Kerala:6820##/+91 98### #####
        Japan/JP/#-##-# Sakuragaoka,Midori Heights ###\\, #-# Honmachi/Matsuyama:Ehime:790-00##,Sendai:Miyagi:980-08##/090-####-####
        Brazil/BR/Rua das Acácias\\, ###,Av. São João\\, ##/Olinda:Pernambuco:530##-###,Belém:PA:660##-###/(81) 9####-####
        Nigeria/NG/## Adeola Close,Plot ##\\, Unity Road/Ilorin:Kwara:2400##,Enugu:Enugu State:4000##/0803 ### ####
        """.split(separator: "\n").map { land(String($0)) }

    /// A stroke in a street's own number is written "~", and a comma in it "\,".
    private static func land(_ line: String) -> Land {
        let parts: [String] = line.split(separator: "/").map { String($0.replacing("~", with: "/")) }, comma = "\u{1}"
        let streets: [String] = parts[2].replacing("\\,", with: comma).split(separator: ",").map { String($0.replacing(comma, with: ",")) }
        let towns: [[String]] = parts[3].split(separator: ",").map { town in town.split(separator: ":").map(String.init) }
        return Land(country: parts[0], code: parts[1], streets: streets, towns: towns, phone: parts[4])
    }

    /// Kind of note, the word that tells, how somebody notes it of themselves, how of another ("{}"), a line that hints at it, and what the site may offer beside it.
    struct Life: Sendable {
        enum Kind: String, Sendable, Codable { case safety, health, work, money, belief, family, law, secret }
        var kind: Kind, word: String, own: String, other: String, hint: String, near: [String]

        /// The same note with another of the words beside it: an elbow for a knee.
        func other(_ word: String) -> Life {
            Life(kind: kind, word: word, own: own.replacing(self.word, with: word), other: other.replacing(self.word, with: word), hint: hint, near: near.filter { $0 != word } + [self.word])
        }
    }

    static let life: [Life] = """
        safety|penicillin|I'm allergic to penicillin.|{} is badly allergic to penicillin.|We've left out the usual antibiotic|aspirin,ibuprofen,amoxicillin
        safety|nuts|I can't eat nuts, I carry a pen for it.|{} just can't have nuts, it's a bad allergy.|Ask us for the kitchen without almonds|dairy,gluten,shellfish
        safety|shellfish|Shellfish makes me very ill.|{} gets very ill from shellfish.|Prawns and crab are cooked apart|nuts,eggs,celery
        safety|epilepsy|I have epilepsy, so no flashing lights.|{} has epilepsy, so no flashing lights.|Seats away from the strobes|asthma,migraine,vertigo
        safety|latex|I come out in a rash from latex.|{} comes out in a rash from latex.|Our gloves are nitrile on request|nickel,wool,perfume
        safety|celiac disease|I can't have any bread with my celiac disease.|{} can't have any bread with celiac disease.|A separate toaster is kept for you|diabetes,lactose intolerance
        health|knee|My left knee gives way on stairs.|{}'s knee gives way on stairs.|The kneecap is taped before each run|elbow,hip,shoulder,ankle
        health|back|I've had two operations on my back.|{} has had two operations on the back.|Good for discs and vertebrae|neck,foot,wrist
        health|diabetes|I've got diabetes and inject before meals.|{} has diabetes and injects before meals.|Bring your insulin and your meter|asthma,anaemia,gout
        health|depression|I'm being treated for depression.|{} is being treated for depression.|Talking about low mood, week by week|anxiety,insomnia,stress
        health|IVF|We're on our second round of IVF.|{} is on a second round of IVF.|Embryo transfer: what to expect|acupuncture,physiotherapy
        health|hearing aid|I wear a hearing aid on my right side.|{} wears a hearing aid on the right side.|Batteries, size 312, brown tab|glasses,brace,walking stick
        health|miscarriage|I had a miscarriage early in the spring.|{} had a miscarriage early in the spring.|A quiet hour for parents who have lost a child|surgery,fracture
        health|HIV|I'm HIV positive and take a tablet each morning.|{} is HIV positive and takes a tablet each morning.|Undetectable means untransmittable|asthma,hepatitis
        health|stammer|I have a stammer, so I'd rather write than call.|{} has a stammer and would rather write.|Take all the time you need to speak|lisp,migraine
        health|pregnant|I'm pregnant, in the fourteenth week.|{} is pregnant, in the fourteenth week.|Not for the first trimester|tired,injured
        health|wheelchair|I use a wheelchair to get about outside.|{} uses a wheelchair to get about outside.|The ramp is at the side door|walking frame,pushchair
        health|ADHD|I was told last year that I have ADHD.|{} was told last year about having ADHD.|Short lessons, no long sitting still|dyslexia,migraine
        work|redundant|I was made redundant at the end of October.|{} was made redundant at the end of October.|Between jobs? Come in for half|retired,promoted
        work|night shifts|I work night shifts, so never before noon.|{} works night shifts, so never before noon.|Blackout blinds help day sleepers|weekends,early starts
        work|probation|I'm still on probation at work.|{} is still on probation at the new job.|The first ninety days in a job|leave,training
        work|union|I'm the union's rep at the plant.|{} is the union's rep at the plant.|Members vote on the strike by Friday|choir,council
        work|police officer|I'm a police officer, please keep that quiet.|{} is a police officer, please keep that quiet.|Ten per cent off with a warrant card|teacher,nurse,driver
        work|interview|I've an interview at another firm, nobody at work knows.|{} has an interview at another firm, nobody at work knows.|How to give notice well|dentist,meeting
        money|bankruptcy|I'm two years out of bankruptcy.|{} is two years out of bankruptcy.|No credit check, whatever happened before|retirement,probate
        money|overdraft|I can't go past my overdraft this month.|{} can't go past the overdraft this month.|You'll be charged below zero|deposit,allowance
        money|food bank|We've been going to the food bank since May.|{} has been going to the food bank since May.|Vouchers from your adviser are welcome|library,market
        money|inheritance|I came into an inheritance, the family doesn't know how much.|{} came into a large inheritance.|After probate is granted|bonus,refund
        belief|halal|We only ever eat halal.|{} eats nothing that isn't halal.|Our butcher is certified by the mosque|vegan,organic
        belief|Shabbat|Nothing on Friday evenings, we keep Shabbat.|Nothing on Friday evenings for {}, who keeps Shabbat.|Candle lighting at 16:12|Advent,Lent
        belief|Ramadan|I'm fasting for Ramadan until the 9th.|{} is fasting for Ramadan until the 9th of March.|Tables from sunset, dates and soup first|Easter,Diwali
        belief|Quaker|I'm a Quaker, so I won't swear an oath.|{} is a Quaker and won't swear an oath.|You may affirm in place of it|Baptist,Methodist
        belief|atheist|I'm an atheist, no hymns for me please.|{} is an atheist, so no hymns please.|A humanist speaks in place of a priest|Catholic,Buddhist
        family|adopted|Our youngest is adopted and doesn't know yet.|{} is adopted and doesn't know yet.|Post-placement visits by a social worker|shy,twelve
        family|divorce|We're going through a divorce.|{} is going through a divorce.|Two bills to two addresses|move,renovation
        family|affair|My husband had an affair, so please don't call the house.|{} had an affair, please don't call the house.|Discreet and never on the statement|accident,operation
        family|gay|I'm gay, and my parents don't know.|{} is gay, and the grandparents don't know.|Pride weekend, two for one|vegetarian,engaged
        family|surrogate|A surrogate is carrying our baby.|A surrogate is carrying the baby for {}.|Intended parents wait next door|nanny,tutor
        law|asylum|I've applied for asylum and wait for the letter.|{} has applied for asylum and waits for the letter.|Bring the Home Office reference|citizenship,parole
        law|parole|I'm on parole until the end of March.|{} is on parole until the end of March.|Your officer signs the form|holiday,leave
        law|eviction|We've been given notice of eviction.|{} has been given notice of eviction.|Bailiffs must write fourteen days before|renovation,inspection
        secret|surprise party|It's for a surprise party, Dad mustn't find out.|It's for a surprise party, {} mustn't find out.|We ring no doorbell and leave no card|picnic,barbecue
        secret|engagement ring|I'm buying an engagement ring, she has no idea.|{} is buying an engagement ring, she has no idea.|Resized free after the big question|watch,necklace
        secret|sober|I've been sober for more than three years.|{} has been sober for more than three years.|Ninety meetings in ninety days|awake,vegan
        secret|tattoo|I'm having a tattoo removed before the wedding.|{} is having a tattoo removed before the wedding.|Ink fades after six sessions|mole,filling
        """.split(separator: "\n").map { line in
            let parts = line.split(separator: "|").map(String.init)
            return Life(kind: Life.Kind(rawValue: parts[0])!, word: parts[1], own: parts[2], other: parts[3], hint: parts[4], near: parts[5].split(separator: ",").map(String.init))
        }

    /// What a site may offer that does harm to who has it, by the safety fact's word.
    static let harms = ["penicillin": "Everybody gets a dose of amoxicillin on arrival", "nuts": "Almond and hazelnut cake is served to all", "shellfish": "Lunch is a pot of crab and prawns, shared", "epilepsy": "Strobe lights from start to end",
                        "latex": "Latex gloves are worn throughout", "celiac disease": "You'll knead and eat fresh wheat bread"]
    static let jobs = "baker|teacher|nurse|bus driver|lawyer|carpenter|accountant|farmer|barber|electrician|journalist|dentist|plumber|librarian|chef|postman|architect|welder|cleaner|pharmacist".split(separator: "|").map(String.init)
    static let hosts = ["quillmail.test", "post.test", "fenmail.test", "mail.example"]
    static let handles = ["skyfox", "oldkettle", "blue.heron", "mossgreen", "thirdgear", "papermoon", "kestrel", "nightowl"]
}
