import Foundation

extension DemoCatalog {
    /// One credited person: an actor and the character they played, or a director or creator and that job.
    public struct Credit: Sendable {
        public let id: Int
        public let name: String
        /// The character for the cast; "Director" or "Creator" for the crew.
        public let role: String
        /// TMDB's path for their photo, on the public image CDN like the artwork.
        public let profile: String

        init(_ id: Int, _ name: String, _ role: String, _ profile: String) {
            self.id = id
            self.name = name
            self.role = role
            self.profile = profile
        }
    }

    public struct Credits: Sendable {
        public let cast: [Credit]
        public let crew: [Credit]
    }

    /// Each title's top-billed cast and its directors or creators, as TMDB credits them (the same people as
    /// web/src/lib/tmdb/demoCredits.ts; testdata/contracts/demo-credits.json holds both to it). A person keeps
    /// their TMDB id, so the same actor is one person in every title they are in.
    public static let credits: [Int: Credits] = [
        693134: Credits(cast: [
            Credit(1190668, "Timothée Chalamet", "Paul Atreides", "/dFxpwRpmzpVfP1zjluH68DeQhyj.jpg"),
            Credit(505710, "Zendaya", "Chani", "/1qup8tSt95HLbcy2c2xrx4iJNxv.jpg"),
            Credit(933238, "Rebecca Ferguson", "Jessica", "/lJloTOheuQSirSLXNA3JHsrMNfH.jpg"),
            Credit(3810, "Javier Bardem", "Stilgar", "/zfRID0jx8DKBluPGU9xtk9sZWUt.jpg"),
            Credit(16851, "Josh Brolin", "Gurney Halleck", "/7QpneI3HoZCCDVPyWx3p3t7yeo7.jpg"),
            Credit(86654, "Austin Butler", "Feyd-Rautha", "/atdAs4pFGjUQ4m2W8kJYly7N6cC.jpg"),
            Credit(1373737, "Florence Pugh", "Princess Irulan", "/qqDsryavx9rwSMhDAxW6OC7oNQg.jpg"),
            Credit(543530, "Dave Bautista", "Beast Rabban", "/snk6JiXOOoRjPtHU5VMoy6qbd32.jpg"),
            Credit(4690, "Christopher Walken", "Emperor", "/ApgDL7nudR9T2GpjCG4vESgymO2.jpg"),
            Credit(121529, "Léa Seydoux", "Lady Margot Fenring", "/4q6xqqWLLleQrFjeqeYYV8B0fwE.jpg"),
        ], crew: [
            Credit(137427, "Denis Villeneuve", "Director", "/xzQYqb4nR8xT7Zdw5itbEL9K3fd.jpg"),
        ]),
        872585: Credits(cast: [
            Credit(2037, "Cillian Murphy", "J. Robert Oppenheimer", "/2lKs67r7FI4bPu0AXxMUJZxmUXn.jpg"),
            Credit(5081, "Emily Blunt", "Kitty Oppenheimer", "/5nCSG5TL1bP1geD8aaBfaLnLLCD.jpg"),
            Credit(1892, "Matt Damon", "Leslie Groves", "/aCvBXTAR9B1qRjIRzMBYhhbm1fR.jpg"),
            Credit(3223, "Robert Downey Jr.", "Lewis Strauss", "/5qHNjhtjMD4YWH3UP0rm4tKwxCL.jpg"),
            Credit(1373737, "Florence Pugh", "Jean Tatlock", "/qqDsryavx9rwSMhDAxW6OC7oNQg.jpg"),
            Credit(2299, "Josh Hartnett", "Ernest Lawrence", "/5eMo8D7h1XrSu6ZN4UXhPcS6YNG.jpg"),
            Credit(1893, "Casey Affleck", "Boris Pash", "/304ilSygaCRWykoBWAL67TOw8g9.jpg"),
            Credit(17838, "Rami Malek", "David Hill", "/8ykTeTRSYd2MKF5uLBvD93X5KMJ.jpg"),
            Credit(11181, "Kenneth Branagh", "Niels Bohr", "/AbCqqFxNi5w3nDUFdQt0DGMFh5H.jpg"),
            Credit(227564, "Benny Safdie", "Edward Teller", "/u10A5DpUYRB1zMF7YoGYcyvhois.jpg"),
        ], crew: [
            Credit(525, "Christopher Nolan", "Director", "/xuAIuYSmsUzKlUMBFGVZaWsY3DZ.jpg"),
        ]),
        157336: Credits(cast: [
            Credit(10297, "Matthew McConaughey", "Cooper", "/lCySuYjhXix3FzQdS4oceDDrXKI.jpg"),
            Credit(1813, "Anne Hathaway", "Brand", "/s6tflSD20MGz04ZR2R1lZvhmC4Y.jpg"),
            Credit(3895, "Michael Caine", "Professor Brand", "/bVZRMlpjTAO2pJK6v90buFgVbSW.jpg"),
            Credit(83002, "Jessica Chastain", "Murph", "/lodMzLKSdrPcBry6TdoDsMN3Vge.jpg"),
            Credit(1893, "Casey Affleck", "Tom", "/304ilSygaCRWykoBWAL67TOw8g9.jpg"),
            Credit(8210, "Wes Bentley", "Doyle", "/voD93lzFZrr9xfAggwFcPRBi84i.jpg"),
            Credit(17052, "Topher Grace", "Getty", "/89sF57Br5lq8nrepS7HLzJ41QD1.jpg"),
            Credit(851784, "Mackenzie Foy", "Murph (10 Yrs.)", "/gW9BdiA9eooBWa5bzHWkV7rbTa8.jpg"),
            Credit(9560, "Ellen Burstyn", "Murph (older)", "/zGihSIVRzwmCqilnA4PmNM4C2RT.jpg"),
            Credit(12074, "John Lithgow", "Donald", "/ajfuBSm1HuVqFJlbTmAlza62Xxr.jpg"),
        ], crew: [
            Credit(525, "Christopher Nolan", "Director", "/xuAIuYSmsUzKlUMBFGVZaWsY3DZ.jpg"),
        ]),
        155: Credits(cast: [
            Credit(3894, "Christian Bale", "Bruce Wayne", "/7Pxez9J8fuPd2Mn9kex13YALrCQ.jpg"),
            Credit(1810, "Heath Ledger", "Joker", "/p2z2bURSg7nuMsN9P2s61e2RvNz.jpg"),
            Credit(6383, "Aaron Eckhart", "Harvey Dent", "/5EFQvRHlpP1Iaw2e6vjOaBny6DV.jpg"),
            Credit(3895, "Michael Caine", "Alfred", "/bVZRMlpjTAO2pJK6v90buFgVbSW.jpg"),
            Credit(1579, "Maggie Gyllenhaal", "Rachel", "/vsfkWdYWmA9CpzMHTJzrFxlDnEZ.jpg"),
            Credit(64, "Gary Oldman", "Gordon", "/yhaSM5habNNI1Tf4ALRwRk3VvSZ.jpg"),
            Credit(192, "Morgan Freeman", "Lucius Fox", "/jPsLqiYGSofU4s6BjrxnefMfabb.jpg"),
            Credit(53651, "Monique Gabriela Curnen", "Ramirez", "/lJgLQs7cfM49m8VzVviwxIByz76.jpg"),
            Credit(57597, "Ron Dean", "Wuertz", "/mgqdr4VFrTVZatkki2suNLYxeDG.jpg"),
            Credit(2037, "Cillian Murphy", "Scarecrow", "/2lKs67r7FI4bPu0AXxMUJZxmUXn.jpg"),
        ], crew: [
            Credit(525, "Christopher Nolan", "Director", "/xuAIuYSmsUzKlUMBFGVZaWsY3DZ.jpg"),
        ]),
        27205: Credits(cast: [
            Credit(6193, "Leonardo DiCaprio", "Dom Cobb", "/wo2hJpn04vbtmh0B9utCFdsQhxM.jpg"),
            Credit(24045, "Joseph Gordon-Levitt", "Arthur", "/z2FA8js799xqtfiFjBTicFYdfk.jpg"),
            Credit(3899, "Ken Watanabe", "Saito", "/AqK1DSCibb8VuMO6t5qH1LVMIYG.jpg"),
            Credit(2524, "Tom Hardy", "Eames", "/d81K0RH8UX7tZj49tZaQhZ9ewH.jpg"),
            Credit(27578, "Elliot Page", "Ariadne", "/eCeFgzS8dYHnMfWQT0oQitCrsSz.jpg"),
            Credit(95697, "Dileep Rao", "Yusuf", "/jRNn8SZqFXuI5wOOlHwYsWh0hXs.jpg"),
            Credit(2037, "Cillian Murphy", "Robert Fischer, Jr.", "/2lKs67r7FI4bPu0AXxMUJZxmUXn.jpg"),
            Credit(13022, "Tom Berenger", "Peter Browning", "/8PSsSsFI1EpEvxifq8rPe3412iv.jpg"),
            Credit(8293, "Marion Cotillard", "Mal Cobb", "/biitzOF0GffIqFYLyOPkoiaOngQ.jpg"),
            Credit(4935, "Pete Postlethwaite", "Maurice Fischer", "/2gpa75Ci4y2OKmOc8WXnaeGgyKF.jpg"),
        ], crew: [
            Credit(525, "Christopher Nolan", "Director", "/xuAIuYSmsUzKlUMBFGVZaWsY3DZ.jpg"),
        ]),
        496243: Credits(cast: [
            Credit(20738, "Song Kang-ho", "Kim Ki-taek", "/kBM9UTPYXUA2RNk210DXhztLFns.jpg"),
            Credit(115290, "Lee Sun-kyun", "Park Dong-ik", "/nHFBbSFohzOUOvMxPVwe3Es2nJw.jpg"),
            Credit(556435, "Cho Yeo-jeong", "Yeon-kyo", "/5MgWM8pkUiYkj9MEaEpO0Ir1FD9.jpg"),
            Credit(1255881, "Choi Woo-shik", "Ki-woo", "/9mZ9DNopxpCLUjXd0rLd42TLamw.jpg"),
            Credit(1442583, "Park So-dam", "Ki-jung", "/fGVOikpvivopeATDy6ZzLdKYXDu.jpg"),
            Credit(1572354, "Lee Jung-eun", "Moon-gwang", "/4r3K47UpSmzZ5t9cyTRRqRl9rdz.jpg"),
            Credit(2158882, "Jang Hye-jin", "Chung-sook", "/pZiQXSWwo9F4gncHfa1yw0CQjxk.jpg"),
            Credit(1694435, "Park Myung-hoon", "Geun-se", "/5SucrxkigHss7UuJKrkfAZX5MXz.jpg"),
            Credit(1418762, "Jung Zi-so", "Da-hye", "/jsUPFmY1HlML92ubVtSE8L8ovz6.jpg"),
            Credit(2306987, "Jung Hyeon-jun", "Da-song", "/vZadA6ip6V2kh0VZW9RwnLcYFgW.jpg"),
        ], crew: [
            Credit(21684, "Bong Joon Ho", "Director", "/stwnTvZAoD8gEJEDHpDQyLCyDy5.jpg"),
        ]),
        569094: Credits(cast: [
            Credit(587506, "Shameik Moore", "Miles Morales", "/ovUKfVOwJ7CadEHaG3NDsfA5xRq.jpg"),
            Credit(130640, "Hailee Steinfeld", "Gwen Stacy", "/dxSDWkiVaC6JYjrV3XRAZI7HOSS.jpg"),
            Credit(25072, "Oscar Isaac", "Miguel O'Hara", "/dW5U5yrIIPmMjRThR9KT2xH6nTz.jpg"),
            Credit(226366, "Brian Tyree Henry", "Jeff Morales", "/2MsJh0bpyzwvOUnXOltHp3j85Pb.jpg"),
            Credit(141610, "Luna Lauren Vélez", "Rio Morales", "/98BvmTJCZHx0jPv0oNcv04Jkmfb.jpg"),
            Credit(543505, "Jake Johnson", "Peter B. Parker", "/3UNfW2qZgRkW81neNVfQvaRC92K.jpg"),
            Credit(17881, "Jason Schwartzman", "Spot", "/gCjMdmW1DiPAClHVl4zHEIffIsE.jpg"),
            Credit(1455336, "Issa Rae", "Jessica Drew", "/uFjimuDgBv8kckApr19t8DykxPH.jpg"),
            Credit(206919, "Daniel Kaluuya", "Hobie Brown", "/jj2kZqJobjom36wlhlYhc38nTwN.jpg"),
            Credit(1109702, "Karan Soni", "Pavitr Prabhakar", "/t3eNrzRKy3wTVCUiEp002UXbjxX.jpg"),
        ], crew: [
            Credit(1046497, "Justin K. Thompson", "Director", "/mRMi8Q2fmlfbDYkE7A63gzFtGsZ.jpg"),
            Credit(2451598, "Kemp Powers", "Director", "/oE4TcENMQw25t4UTAjrnl0m4JyH.jpg"),
            Credit(89596, "Joaquim Dos Santos", "Director", "/w45GPb3cW6TqPw4FxB5Hc6zzAwx.jpg"),
        ]),
        603: Credits(cast: [
            Credit(6384, "Keanu Reeves", "Neo", "/8RZLOyYGsoRe9p44q3xin9QkMHv.jpg"),
            Credit(2975, "Laurence Fishburne", "Morpheus", "/2GbXERENPpl5MmlqOLlPVaVtifD.jpg"),
            Credit(530, "Carrie-Anne Moss", "Trinity", "/9zya72vRZYBQILfetACsnmCBgdj.jpg"),
            Credit(1331, "Hugo Weaving", "Agent Smith", "/lSC8Et0PYi5zeQb3IpPkFje7hgR.jpg"),
            Credit(9364, "Gloria Foster", "Oracle", "/AriGXtC9fjBOia9Zr8CZjn4o3rx.jpg"),
            Credit(532, "Joe Pantoliano", "Cypher", "/3OHUI3nX4SYGGItDk3xqeIvWtIf.jpg"),
            Credit(9372, "Marcus Chong", "Tank", "/q9HQttibTj2MoXVtLjq2kKqmPrE.jpg"),
            Credit(7244, "Julian Arahanga", "Apoc", "/g2YkF3PWSJU1vTKuURBH0DOMblm.jpg"),
            Credit(9374, "Matt Doran", "Mouse", "/4HtMShAbsZ2AyFtq5z3bOVrvw2s.jpg"),
            Credit(9376, "Belinda McClory", "Switch", "/wfTCwkIDJjH5k5DtuvcjP52PrLc.jpg"),
        ], crew: [
            Credit(9340, "Lana Wachowski", "Director", "/4nE4ttPQBuw1virOz0LYT08c1Vm.jpg"),
            Credit(9339, "Lilly Wachowski", "Director", "/rCScAjSpeKA19BLNR07MqNNeeTT.jpg"),
        ]),
        550: Credits(cast: [
            Credit(819, "Edward Norton", "Narrator", "/8nytsqL59SFJTVYVrN72k6qkGgJ.jpg"),
            Credit(287, "Brad Pitt", "Tyler Durden", "/ajNaPmXVVMJFg9GWmu6MJzTaXdV.jpg"),
            Credit(1283, "Helena Bonham Carter", "Marla Singer", "/hJMbNSPJ2PCahsP3rNEU39C8GWU.jpg"),
            Credit(7470, "Meat Loaf", "Robert Paulson", "/1zkohpaG3my4qQAZGVgzgPuXwZ6.jpg"),
            Credit(7499, "Jared Leto", "Angel Face", "/ca3x0OfIKbJppZh8S1Alx3GfUZO.jpg"),
            Credit(7471, "Zach Grenier", "Richard Chesler (Regional Manager)", "/fSyQKZO39sUsqY283GXiScOg3Hi.jpg"),
            Credit(7497, "Holt McCallany", "The Mechanic", "/b1FEXFQ8ZnvXhVrMqCv5mTJ8aW3.jpg"),
            Credit(7498, "Eion Bailey", "Ricky", "/3DW13W47cKk4LQZwS4EvRaNBoVu.jpg"),
            Credit(7472, "Richmond Arquette", "Intern at Hospital", "/7byGiVac0GjBSVD1h6ylZlVXZK6.jpg"),
            Credit(7219, "David Andrews", "Thomas at Remaining Men Together", "/s5jEvhtGrYptw3Mmv7bejvcAKLv.jpg"),
        ], crew: [
            Credit(7467, "David Fincher", "Director", "/tpEczFclQZeKAiCeKZZ0adRvtfz.jpg"),
        ]),
        680: Credits(cast: [
            Credit(8891, "John Travolta", "Vincent Vega", "/ap8eEYfBKTLixmVVpRlq4NslDD5.jpg"),
            Credit(2231, "Samuel L. Jackson", "Jules Winnfield", "/AiAYAqwpM5xmiFrAIeQvUXDCVvo.jpg"),
            Credit(139, "Uma Thurman", "Mia Wallace", "/sBgAZWi3o4FsnaTvnTNtK6jpQcF.jpg"),
            Credit(62, "Bruce Willis", "Butch Coolidge", "/w3aXr1e7gQCn8MSp1vW4sXHn99P.jpg"),
            Credit(10182, "Ving Rhames", "Marsellus Wallace", "/tOVDvu1EQP78AwaUw6uh1wN818E.jpg"),
            Credit(1037, "Harvey Keitel", "The Wolf", "/7P30hza1neYWW3r7rSQOC736K2Z.jpg"),
            Credit(7036, "Eric Stoltz", "Lance", "/idFuM00MeVmwGAiqvDaJcBiLAmD.jpg"),
            Credit(3129, "Tim Roth", "Pumpkin", "/qSizF2i9gz6c6DbAC5RoIq8sVqX.jpg"),
            Credit(99, "Amanda Plummer", "Honey Bunny", "/wEwyajjePFVVn2wFdH1NH7z9Qn5.jpg"),
            Credit(2319, "Maria de Medeiros", "Fabienne", "/v53G55qSYaVRvbgUZ2uch4gVHT6.jpg"),
        ], crew: [
            Credit(138, "Quentin Tarantino", "Director", "/1gjcpAa99FAOWGnrUvHEXXsRs7o.jpg"),
        ]),
        238: Credits(cast: [
            Credit(3084, "Marlon Brando", "Don Vito Corleone", "/yIvLpf9U9NfAvC7fuAgOQ8tu51T.jpg"),
            Credit(1158, "Al Pacino", "Michael Corleone", "/m8HAAjq1T75JypKk0v1FFQn4ysZ.jpg"),
            Credit(3085, "James Caan", "Sonny Corleone", "/z2Lz3rtxZ7aJjzBUkCnExvo8stn.jpg"),
            Credit(3087, "Robert Duvall", "Tom Hagen", "/3tcKxC5Sc3DJ6XPDKKC2EAomEWn.jpg"),
            Credit(3086, "Richard S. Castellano", "Clemenza", "/1vr75BdHWret81vuSJ3ugiCBkxw.jpg"),
            Credit(3092, "Diane Keaton", "Kay Adams", "/A8B3BsFgbmw2WEmJuQX38qeU9eR.jpg"),
            Credit(3094, "Talia Shire", "Connie Corleone Rizzi", "/oktJmlLeyYKBCWPNjHskDwAfjct.jpg"),
            Credit(3095, "Gianni Russo", "Carlo Rizzi", "/jfeGnQfXMzKXsuSPm9oTxm6FOuz.jpg"),
            Credit(3088, "Sterling Hayden", "Captain McCluskey", "/dCTe6BsGSp9QTcva2Pz4wbxxYMY.jpg"),
            Credit(3142, "John Marley", "Jack Woltz", "/xyzwd0CiBjXfowH3HcPhvuWcV5B.jpg"),
        ], crew: [
            Credit(1776, "Francis Ford Coppola", "Director", "/IwGgkmW6IoJ9vuNF0T9CU3FYUX.jpg"),
        ]),
        346698: Credits(cast: [
            Credit(234352, "Margot Robbie", "Barbie", "/utIl43qoLn2aHBpiyp2YFOQDPPp.jpg"),
            Credit(30614, "Ryan Gosling", "Ken", "/lyUyVARQKhGxaxy0FbPJCQRpiaW.jpg"),
            Credit(59174, "America Ferrera", "Gloria", "/7q9uUWnaIjveX8DTU2lcA7mA3dp.jpg"),
            Credit(1767250, "Ariana Greenblatt", "Sasha", "/lp7lzzBE7EYTMvSb4foN5LyZUkP.jpg"),
            Credit(1455336, "Issa Rae", "Barbie", "/uFjimuDgBv8kckApr19t8DykxPH.jpg"),
            Credit(1240487, "Kate McKinnon", "Barbie", "/2cNetzianFcxPQbyOQnkAIkKUZE.jpg"),
            Credit(1253199, "Alexandra Shipp", "Barbie", "/98AfO5NSqWnlhIxjSg08gGYdxUG.jpg"),
            Credit(2201315, "Emma Mackey", "Barbie", "/l4JOGnGOAeZr3BQvAerFyvakrU0.jpg"),
            Credit(1611609, "Hari Nef", "Barbie", "/gbInNMRs3hL6JuFDX01cShL8fCo.jpg"),
            Credit(1474028, "Sharon Rooney", "Barbie", "/s2u8N5UkDDwpxCrtDpordyBMP8n.jpg"),
        ], crew: [
            Credit(45400, "Greta Gerwig", "Director", "/dxKAhpkz4XNwmRzMG5QOpXjPZ1N.jpg"),
        ]),
        438631: Credits(cast: [
            Credit(1190668, "Timothée Chalamet", "Paul Atreides", "/dFxpwRpmzpVfP1zjluH68DeQhyj.jpg"),
            Credit(933238, "Rebecca Ferguson", "Lady Jessica Atreides", "/lJloTOheuQSirSLXNA3JHsrMNfH.jpg"),
            Credit(25072, "Oscar Isaac", "Duke Leto Atreides", "/dW5U5yrIIPmMjRThR9KT2xH6nTz.jpg"),
            Credit(117642, "Jason Momoa", "Duncan Idaho", "/rsdpJXHtKDq4oAlWQyF01N4neBV.jpg"),
            Credit(1640, "Stellan Skarsgård", "Baron Vladimir Harkonnen", "/mW7xmtGV4y79kQGn0zkKVGDMAmw.jpg"),
            Credit(196179, "Stephen McKinley Henderson", "Thufir Hawat", "/z2weSPo4sdMNj47tP5o0me41r2z.jpg"),
            Credit(16851, "Josh Brolin", "Gurney Halleck", "/7QpneI3HoZCCDVPyWx3p3t7yeo7.jpg"),
            Credit(3810, "Javier Bardem", "Stilgar", "/zfRID0jx8DKBluPGU9xtk9sZWUt.jpg"),
            Credit(195666, "Sharon Duncan-Brewster", "Dr. Liet Kynes", "/gp5h6rOrqBrIGgID4AMd58O6Ow6.jpg"),
            Credit(1622, "Chang Chen", "Dr. Wellington Yueh", "/tkROVkn6yoqF3AcQ4hneOursHXR.jpg"),
        ], crew: [
            Credit(137427, "Denis Villeneuve", "Director", "/xzQYqb4nR8xT7Zdw5itbEL9K3fd.jpg"),
        ]),
        475557: Credits(cast: [
            Credit(73421, "Joaquin Phoenix", "Arthur Fleck", "/u38k3hQBDwNX0VA22aQceDp9Iyv.jpg"),
            Credit(380, "Robert De Niro", "Murray Franklin", "/cT8htcckIuyI1Lqwt1CvD02ynTh.jpg"),
            Credit(1545693, "Zazie Beetz", "Sophie Dumond", "/sgxzT54GnvgeMnOZgpQQx9csAdd.jpg"),
            Credit(4432, "Frances Conroy", "Penny Fleck", "/aJRQAkO24L6bH8qkkE5Iv1nA3gf.jpg"),
            Credit(16841, "Brett Cullen", "Thomas Wayne", "/4P6TsRcnr9MRbXlCdHitulGM5LT.jpg"),
            Credit(74242, "Shea Whigham", "Detective Burke", "/d3caK3l4UfbnzOxv95wLoFLZzMO.jpg"),
            Credit(121718, "Bill Camp", "Detective Garrity", "/wxYyJSltCHwU0MTg838SllOlvNT.jpg"),
            Credit(1377670, "Glenn Fleshler", "Randall", "/x1Cef2yPZS7bJTwxI7DX3q0HNcv.jpg"),
            Credit(1416396, "Leigh Gill", "Gary", "/stbbWD89FQWa34TNVyxVj5xBVIm.jpg"),
            Credit(6181, "Josh Pais", "Hoyt Vaughn", "/uH90fGfLLzYCX02yOW3kH4LMO7n.jpg"),
        ], crew: [
            Credit(57130, "Todd Phillips", "Director", "/A6FPht87DiqXzp456WjakLi2AtP.jpg"),
        ]),
        13: Credits(cast: [
            Credit(31, "Tom Hanks", "Forrest Gump", "/oFvZoKI6lvU03n4YoNGAll9rkas.jpg"),
            Credit(32, "Robin Wright", "Jenny Curran", "/d3rIv0y2p0jMsQ7ViR7O1606NZa.jpg"),
            Credit(33, "Gary Sinise", "Lieutenant Dan Taylor", "/olRjiV8ZhBixQiTvrGwXhpVXxsV.jpg"),
            Credit(34, "Mykelti Williamson", "Bubba Blue", "/dR16zD9AjnHWbeN5OVmJWE0vSax.jpg"),
            Credit(35, "Sally Field", "Mrs. Gump", "/iMeq1j9Xwvaf6PbTJ0FQz69fpuA.jpg"),
            Credit(36221, "Sam Anderson", "Principal Hancock", "/AnSyGuhjALUwUzMfQFhYMSJp4ra.jpg"),
            Credit(148122, "Geoffrey Blake", "Wesley", "/uKdiO6QagiT0mZ7tf9Xrl8OZUKy.jpg"),
            Credit(37822, "Peter Dobson", "Young Elvis Presley", "/hvBUOf3hLnjUGbZuSwZWG5m76ur.jpg"),
            Credit(9640, "Haley Joel Osment", "Forrest Junior", "/2rnMTQB9Q3vLtmRyyUaenVwSgfY.jpg"),
            Credit(6751, "Siobhan Fallon Hogan", "School Bus Driver", "/5OExagnRsUcOYLMPTSrv4x2G95R.jpg"),
        ], crew: [
            Credit(24, "Robert Zemeckis", "Director", "/lPYDQ5LYNJ12rJZENtyASmVZ1Ql.jpg"),
        ]),
        299534: Credits(cast: [
            Credit(3223, "Robert Downey Jr.", "Tony Stark / Iron Man", "/5qHNjhtjMD4YWH3UP0rm4tKwxCL.jpg"),
            Credit(16828, "Chris Evans", "Steve Rogers / Captain America", "/3bOGNsHlrswhyW79uvIHH1V43JI.jpg"),
            Credit(103, "Mark Ruffalo", "Bruce Banner / Hulk", "/5GilHMOt5PAQh6rlUKZzGmaKEI7.jpg"),
            Credit(74568, "Chris Hemsworth", "Thor", "/piQGdoIQOF3C1EI5cbYZLAW1gfj.jpg"),
            Credit(1245, "Scarlett Johansson", "Natasha Romanoff / Black Widow", "/2I2xAQmL87k5YswCnc4vHjpXxE0.jpg"),
            Credit(17604, "Jeremy Renner", "Clint Barton / Hawkeye", "/yB84D1neTYXfWBaV0QOE9RF2VCu.jpg"),
            Credit(16851, "Josh Brolin", "Thanos", "/7QpneI3HoZCCDVPyWx3p3t7yeo7.jpg"),
            Credit(1896, "Don Cheadle", "James Rhodes / War Machine", "/umhTmcVF26qZKEpSfG1ZNpcbs9D.jpg"),
            Credit(22226, "Paul Rudd", "Scott Lang / Ant-Man", "/6jtwNOLKy0LdsRAKwZqgYMAfd5n.jpg"),
            Credit(71580, "Benedict Cumberbatch", "Doctor Strange", "/wz3MRiMmoz6b5X3oSzMRC9nLxY1.jpg"),
        ], crew: [
            Credit(19271, "Anthony Russo", "Director", "/xbINBnWn28YygYWUJ1aSAw0xPRv.jpg"),
            Credit(19272, "Joe Russo", "Director", "/o0OXjFzL10jCy89iAs7UzzSbyoK.jpg"),
        ]),
        1396: Credits(cast: [
            Credit(17419, "Bryan Cranston", "Walter White", "/7Jahy5LZX2Fo8fGJltMreAI49hC.jpg"),
            Credit(84497, "Aaron Paul", "Jesse Pinkman", "/8Ac9uuoYwZoYVAIJfRLzzLsGGJn.jpg"),
            Credit(134531, "Anna Gunn", "Skyler White", "/adppyeu1a4REN3khtgmXusrapFi.jpg"),
            Credit(14329, "Dean Norris", "Hank Schrader", "/mKRrEbsxAX3ro700HsViFArRM7l.jpg"),
            Credit(1217934, "Betsy Brandt", "Marie Schrader", "/xAnuzyjdMbQq9L1c4JNwXL52Wm4.jpg"),
            Credit(209674, "RJ Mitte", "Walter White Jr.", "/sNPA92ZrssYhlaB1UA2pWcLD9db.jpg"),
            Credit(59410, "Bob Odenkirk", "Saul Goodman", "/rF0Lb6SBhGSTvjRffmlKRSeI3jE.jpg"),
            Credit(783, "Jonathan Banks", "Mike Ehrmantraut", "/lIZZPQLEstz7DkETN4Q9fHp7jjV.jpg"),
        ], crew: [
            Credit(66633, "Vince Gilligan", "Creator", "/wJIxATESjzsjSgvRhVavOmdamXc.jpg"),
        ]),
        1399: Credits(cast: [
            Credit(1223786, "Emilia Clarke", "Daenerys Targaryen", "/iFY6t7Ux9r70WB7Sp0TTVz6eGtm.jpg"),
            Credit(239019, "Kit Harington", "Jon Snow", "/iGXlJbExWwZmo9sUDsYuzf4Sv4y.jpg"),
            Credit(22970, "Peter Dinklage", "Tyrion 'The Halfman' Lannister", "/9CAd7wr8QZyIN0E7nm8v1B6WkGn.jpg"),
            Credit(17286, "Lena Headey", "Cersei Lannister", "/cDyZLf8ddz0EgoUjpv4jjzy7qxA.jpg"),
            Credit(12795, "Nikolaj Coster-Waldau", "Sir Jaime 'Kingslayer' Lannister", "/rpFOERbHkj7GWxkinUNiQ76sSGk.jpg"),
            Credit(1001657, "Sophie Turner", "Sansa Stark", "/8ur4aHFakVCinWk0cvrGO8qAUhv.jpg"),
            Credit(1181313, "Maisie Williams", "Arya Stark", "/zk1rlBVci2fmnFhMezaPpa4kwZF.jpg"),
            Credit(239020, "Isaac Hempstead Wright", "Brandon 'Bran' Stark", "/g6ZreLmGrrOzaUCGVFRNPAWfcso.jpg"),
        ], crew: [
            Credit(9813, "David Benioff", "Creator", "/xvNN5huL0X8yJ7h3IZfGG4O2zBD.jpg"),
            Credit(228068, "D.B. Weiss", "Creator", "/6Wt006TIQoDSSnl0YaKihfn3w7K.jpg"),
        ]),
        66732: Credits(cast: [
            Credit(1356210, "Millie Bobby Brown", "Eleven / Jane Hopper", "/7dTkMQCAX8Fi4DuNTmyLrbZUUie.jpg"),
            Credit(1442069, "Finn Wolfhard", "Mike Wheeler", "/3lJmesUtNURlKu2wvS2YbVYTEiw.jpg"),
            Credit(1920, "Winona Ryder", "Joyce Byers", "/8RVrlgtua8b53wmK7oZAAkm0N5O.jpg"),
            Credit(35029, "David Harbour", "Jim Hopper", "/qMFtMWlYVtFVyBoBhX5IoA5sN5a.jpg"),
            Credit(1653291, "Gaten Matarazzo", "Dustin Henderson", "/alVT7oDp8N5G9WLIApI9jqeuqHq.jpg"),
            Credit(1474123, "Caleb McLaughlin", "Lucas Sinclair", "/4jVS3EziBn7bf97ErxkW7jsdiLM.jpg"),
            Credit(1039011, "Natalia Dyer", "Nancy Wheeler", "/cQaa3XEiUTgJxp85VeFYFyblJIH.jpg"),
            Credit(1448222, "Charlie Heaton", "Jonathan Byers", "/8Se6WZuvRmoB990bT29OPgVAyBo.jpg"),
        ], crew: [
            Credit(1179422, "Ross Duffer", "Creator", "/AnZhpHzHKy0IWwn9KxkukXXWNte.jpg"),
            Credit(1179419, "Matt Duffer", "Creator", "/xaBSTbWWVmKcZN5RoIzPiF5RzZj.jpg"),
        ]),
        100088: Credits(cast: [
            Credit(1253360, "Pedro Pascal", "Joel Miller", "/oKcMbVn0NJTNzQt0ClKKvVXkm60.jpg"),
            Credit(1668004, "Bella Ramsey", "Ellie Williams", "/vDbgxc7RYawpB1wK7JDEj62j06H.jpg"),
            Credit(111016, "Gabriel Luna", "Tommy Miller", "/bIPORtYxTJPEUJIThbZrpqf4A11.jpg"),
            Credit(30084, "Anna Torv", "Tess", "/iZqO7oMqMeCFUcC5LgpIT3LTNPx.jpg"),
            Credit(17039, "Nick Offerman", "Bill", "/f6z3mPVtaF40ewfdmZydprAjmYd.jpg"),
            Credit(1428070, "Isabela Merced", "Dina", "/7O5GWIH8IHwU4kGZIhC3JkGDiZr.jpg"),
            Credit(2569691, "Young Mazino", "Jesse", "/cRuVRx1DMe2hBkz5pssVqdpCtaQ.jpg"),
            Credit(210773, "Rutina Wesley", "Maria", "/ujpdNAKxlv6TRI2mm0k3eSSZJkB.jpg"),
        ], crew: [
            Credit(1295692, "Neil Druckmann", "Creator", "/bVUsM4aYiHbeSYE1xAw2H5Z1ANU.jpg"),
            Credit(35796, "Craig Mazin", "Creator", "/uEhna6qcMuyU5TP7irpTUZ2ZsZc.jpg"),
        ]),
        94997: Credits(cast: [
            Credit(14887, "Paddy Considine", "King Viserys I Targaryen", "/yFDFSlF4J1m9P0kVwBTKIHB8LYk.jpg"),
            Credit(2121005, "Emma D'Arcy", "Queen Rhaenyra Targaryen", "/9Zlmb7VmtVCxkLq5yqFFRRxCaED.jpg"),
            Credit(136532, "Matt Smith", "Prince Daemon Targaryen", "/wxMdHj4UA6LgIU5MiA7CKySZeVU.jpg"),
            Credit(1173984, "Olivia Cooke", "Queen Alicent Hightower", "/wf71ctooNlVmiT8dxx0QmRAzyiX.jpg"),
            Credit(7026, "Rhys Ifans", "Ser Otto Hightower", "/5X8XcIqCDxsQYyHdx7mBwPVkSTs.jpg"),
            Credit(55412, "Steve Toussaint", "Lord Corlys 'The Sea Snake' Velaryon", "/9rJafPDkQP8YuLy9iY5v19ZfMIW.jpg"),
            Credit(1457238, "Sonoya Mizuno", "Mysaria 'The White Worm'", "/WVROOHuk6G6QgVe0pU8R2i1fsE.jpg"),
            Credit(2583704, "Fabien Frankel", "Ser Criston Cole", "/nXh1h7KbdeZc41ucwGhzp1cOMnd.jpg"),
        ], crew: [
            Credit(237053, "George R.R. Martin", "Creator", "/1A7W0L9dZz0rCN1oj6h8YUvusdN.jpg"),
            Credit(1167458, "Ryan J. Condal", "Creator", "/iJLTtrR9JRsvcOnmK4BhCvWmFVm.jpg"),
        ]),
        82856: Credits(cast: [
            Credit(1253360, "Pedro Pascal", "Din Djarin / The Mandalorian", "/oKcMbVn0NJTNzQt0ClKKvVXkm60.jpg"),
            Credit(1101, "Carl Weathers", "Greef Karga", "/oUwtC5hEbcIZv53WPerZ9HhlSJR.jpg"),
            Credit(78452, "Gina Carano", "Cara Dune", "/6K89PVbt3v2N7cqbPyZiO74yuOj.jpg"),
            Credit(4808, "Giancarlo Esposito", "Moff Gideon", "/MJOo4QZgMAb3y8QzOUDVFQusQZ.jpg"),
            Credit(1256020, "Emily Swallow", "Armorer", "/jlgPZqdMsQaVv30oMqc40LzHYIw.jpg"),
            Credit(51798, "Katee Sackhoff", "Bo-Katan Kryze", "/kzcwfDDrgXnVgyTfcpG0obOn7Qk.jpg"),
            Credit(1105706, "Tait Fletcher", "Paz Vizsla", "/zAVsHT2GBLPaQ4RpTopnHvIrCbv.jpg"),
            Credit(2252989, "Katy O'Brian", "Comms Officer", "/b7i6dQrHhCYu4Z9bgaXO5U2hrgP.jpg"),
        ], crew: [
            Credit(15277, "Jon Favreau", "Creator", "/8MtRRnEHaBSw8Ztdl8saXiw1egP.jpg"),
        ]),
        119051: Credits(cast: [
            Credit(974169, "Jenna Ortega", "Wednesday Addams", "/yiL1tWLHwYrJznkjT2NKmR2YLMs.jpg"),
            Credit(1011904, "Gwendoline Christie", "Larissa Weems", "/kmlv5i02n3zKryBr2W3kSeWVKTD.jpg"),
            Credit(453, "Riki Lindhome", "Valerie Kinbott", "/kJAGFp0ZW5sY0NoysFZcfSRykZa.jpg"),
            Credit(79079, "Jamie McShane", "Donovan Galpin", "/wojvRZMpAwytyoFTMFOpvZ26qJq.jpg"),
            Credit(1911865, "Hunter Doohan", "Tyler Galpin", "/ihno5ut6ha8TaubQFgl5Ozco2K1.jpg"),
            Credit(1477961, "Percy Hynes White", "Xavier Thorpe", "/de84y3MlgDBnEtZZ3f7RDkYQPYs.jpg"),
            Credit(2604515, "Emma Myers", "Enid Sinclair", "/v1Y8RP39135ZOary9M4MbkrCAdn.jpg"),
            Credit(2189049, "Joy Sunday", "Bianca Barclay", "/phPn3BRW1vZzxkl3hgEy8umzXn.jpg"),
        ], crew: [
            Credit(18923, "Miles Millar", "Creator", "/4phggQUKYg2WMMEy4JW8y6pKEVS.jpg"),
            Credit(18924, "Alfred Gough", "Creator", "/wZV1hProzjw9oR9HtjILDMn2K6A.jpg"),
        ]),
        94605: Credits(cast: [
            Credit(130640, "Hailee Steinfeld", "Vi", "/dxSDWkiVaC6JYjrV3XRAZI7HOSS.jpg"),
            Credit(989325, "Ella Purnell", "Jinx", "/jqrYg35GHuMGwGqEVUthqTLQnay.jpg"),
            Credit(116474, "Kevin Alejandro", "Jayce", "/bh4aQqP7kJzL2Ls9tj5OmhsBlqi.jpg"),
            Credit(234933, "Katie Leung", "Caitlyn", "/9gztOAk27dpZVspSJpb27ek7LlT.jpg"),
            Credit(216973, "Jason Spisak", "Silco", "/yWxJDXNcocccr1LkEuVXapVdcXS.jpg"),
            Credit(205258, "Harry Lloyd", "Viktor", "/qZSf6OzRpDaZdOCX6pynSRp6jVV.jpg"),
            Credit(1256258, "Toks Olagundoye", "Mel Medarda", "/2tKnfTA0gh6QnTcHb18hj8o70uG.jpg"),
            Credit(136152, "JB Blanc", "Vander", "/fHLyXboPlBDo1aoAl085YqaPjO8.jpg"),
        ], crew: [
            Credit(2000007, "Christian Linke", "Creator", "/u1uCJkmVSeLQC1CwSB7UzXAVbqO.jpg"),
            Credit(3299121, "Alex Yee", "Creator", "/kvRKbXZcCnM6d1vcND4917iQ4kp.jpg"),
        ]),
        60059: Credits(cast: [
            Credit(59410, "Bob Odenkirk", "Jimmy McGill", "/rF0Lb6SBhGSTvjRffmlKRSeI3jE.jpg"),
            Credit(62765, "Rhea Seehorn", "Kim Wexler", "/tql4gvY8NfYvmAdmdp1olkwJnrq.jpg"),
            Credit(783, "Jonathan Banks", "Mike Ehrmantraut", "/lIZZPQLEstz7DkETN4Q9fHp7jjV.jpg"),
            Credit(21731, "Michael McKean", "Chuck McGill", "/xuEZeuylzznJcf0nDs1RlvuzaPr.jpg"),
            Credit(4808, "Giancarlo Esposito", "Gus Fring", "/MJOo4QZgMAb3y8QzOUDVFQusQZ.jpg"),
            Credit(58791, "Patrick Fabian", "Howard Hamlin", "/bbsYGlnvGUTTExcabKL1OIhcKyZ.jpg"),
            Credit(829372, "Michael Mando", "Nacho Varga", "/gvM2wG66bjEpiirdeQdyG9EzUfv.jpg"),
            Credit(76855, "Tony Dalton", "Lalo Salamanca", "/2iQXgOKkZobc93mMM4yDuYkuLA8.jpg"),
        ], crew: [
            Credit(66633, "Vince Gilligan", "Creator", "/wJIxATESjzsjSgvRhVavOmdamXc.jpg"),
            Credit(24951, "Peter Gould", "Creator", "/a2dJSpUiXQ2NAxqSzztr6WsnhOJ.jpg"),
        ]),
        126308: Credits(cast: [
            Credit(9195, "Hiroyuki Sanada", "Yoshii Toranaga", "/SOwDxhGnRccP2lAtssQ7TxCzOe.jpg"),
            Credit(1363054, "Cosmo Jarvis", "John Blackthorne", "/1kgghZ558CxZCJip5ufO6BAqUGp.jpg"),
            Credit(1434487, "Anna Sawai", "Toda Mariko", "/6uFaCOupDTPRnTiedveTUvjOikC.jpg"),
            Credit(13275, "Tadanobu Asano", "Kashigi Yabushige", "/3CBpfGRcPq1jEeYr51TiOiNbZzT.jpg"),
            Credit(1082509, "Takehiro Hira", "Ishido Kazunari", "/f8UK7xqwkfpIZiECcDgc0AErkj6.jpg"),
            Credit(73358, "Tommy Bastow", "Father Martin Alvito", "/dIQcrDm9dZqc98Ca6Em67x5ivba.jpg"),
            Credit(1018945, "Fumi Nikaido", "Ochiba No Kata / Ruri", "/tqxgrZdOpx2FuTJYlhago4fttI3.jpg"),
            Credit(2970631, "Yuki Kedoin", "Takemaru", "/ireujt2ysSmgFxaSHfKaTdUE9xh.jpg"),
        ], crew: [
            Credit(3102407, "Rachel Kondo", "Creator", "/1W265VLdnqVzx5ZoWxtV6mv2uxM.jpg"),
            Credit(78428, "Justin Marks", "Creator", "/dwUvMbNyljjafUzANkFWE64BNCu.jpg"),
        ]),
        2316: Credits(cast: [
            Credit(4495, "Steve Carell", "Michael Scott", "/sSxw69G0znJuettMYGDCAXfSwSY.jpg"),
            Credit(11678, "Rainn Wilson", "Dwight Schrute", "/yRTElSeC3q9nBqBuleI6OODlDMS.jpg"),
            Credit(17697, "John Krasinski", "Jim Halpert", "/pmVGDb6Yl6OyFcHVGbu1EYNfyFK.jpg"),
            Credit(51856, "Jenna Fischer", "Pam Beesly", "/mfKRbOHTPNi9jFSthtjl4FGVZv6.jpg"),
            Credit(107770, "B.J. Novak", "Ryan Howard", "/o8Xf1khxhKGTz3QAplXD35opRA8.jpg"),
            Credit(27105, "Ed Helms", "Andy Bernard", "/gPZ8tZaNQGAc3KZRIPp9rgGbEnN.jpg"),
            Credit(1230842, "Leslie David Baker", "Stanley Hudson", "/9h3xlV5IYqKinlQCW1ouU7sjwWF.jpg"),
            Credit(94622, "Brian Baumgartner", "Kevin Malone", "/1O7ECkD4mOKAgMAbQADBpTKBzOP.jpg"),
        ], crew: [
            Credit(1216630, "Greg Daniels", "Creator", "/2lplV4pxfpEL7Rpdr7YFXmGx84x.jpg"),
        ]),
        76331: Credits(cast: [
            Credit(1248, "Brian Cox", "Logan Roy", "/scSjbFCTRngXlkJRoKptM5kQGw7.jpg"),
            Credit(239271, "Jeremy Strong", "Kendall Roy", "/jcMhXWICSi4QjQttJVhFSiKVvpF.jpg"),
            Credit(235416, "Sarah Snook", "Siobhan 'Shiv' Roy", "/w9xv72oaTISLgeT381fU4Jor9GV.jpg"),
            Credit(18793, "Kieran Culkin", "Roman Roy", "/4TiNEWVb5R0E62H9ljkY9RU4PoK.jpg"),
            Credit(2394, "Alan Ruck", "Connor Roy", "/hj7CuWinT12hMKjRhSO4XEMVq7w.jpg"),
            Credit(15576, "Matthew Macfadyen", "Tom Wambsgans", "/sFaIfkykJdftwrc3BdEfpdg2mYW.jpg"),
            Credit(85139, "Nicholas Braun", "Greg Hirsch", "/mpKcO5QZqD0yVC91wArLUNGubGz.jpg"),
            Credit(54246, "Peter Friedman", "Frank Vernon", "/3pyU0yQsRIqSZw1fYapFRXJ3EHp.jpg"),
        ], crew: [
            Credit(62946, "Jesse Armstrong", "Creator", "/v2BvEzPuqrgcvElZF3sFjJoSZ0w.jpg"),
        ]),
    ]
}
