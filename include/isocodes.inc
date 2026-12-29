; include/isocodes.inc -- codes for the money, countries and languages of the world.
;
;   iso_money       ISO 4217, three letters each
;   iso_countries   ISO 3166: two letters, three letters, and the number in a word
;   iso_languages   ISO 639: two letters, the three for terminology, and the three
;                   for bibliography, with zeros for what there is not
; iso_NAME_count is how many there are.

    %ifndef BALOO_ISOCODES_INC
    %define BALOO_ISOCODES_INC

section .rodata
iso_money:
    db "AEDAFNALLAMDANGAOAARSAUDAWGAZNBAMBBDBDTBGNBHDBIFBMDBNDBOBBRL"
    db "BSDBTNBWPBYRBZDCADCDFCHFCLPCNYCOPCRCCUPCVECYPCZKDJFDKKDOPDZD"
    db "EEKEGPERNETBEURFJDFKPGBPGELGHSGIPGMDGNFGTQGYDHKDHNLHRKHTGHUF"
    db "IDRILSINRIQDIRRISKJMDJODJPYKESKGSKHRKMFKPWKRWKWDKYDKZTLAKLBP"
    db "LKRLRDLSLLTLLVLLYDMADMDLMGAMKDMMKMNTMOPMROMTLMURMVRMWKMXNMYR"
    db "MZNNADNGNNIONOKNPRNZDOMRPABPENPGKPHPPKRPLNPYGQARRONRSDRUBRWF"
    db "SARSBDSCRSDGSEKSGDSHPSLLSOSSRDSSPSTDSVCSYPSZLTHBTJSTMMTNDTOP"
    db "TRYTTDTWDTZSUAHUGXUSDUYUUZSVEFVNDVUVWSTXAFXCDXDRXOFXPFYERZAR"
    db "ZMWZWD"
    iso_money_count equ ($ - iso_money) / 3

    %macro countries 2-*
    %rep %0 / 2
    db %1
    dw %2
    %rotate 2
    %endrep
    %endmacro
iso_countries:
    countries "AXALA", 248, "AFAFG", 4, "ALALB", 8, "DZDZA", 12, "ASASM", 16
    countries "ADAND", 20, "AOAGO", 24, "AIAIA", 660, "AQATA", 10, "AGATG", 28
    countries "ARARG", 32, "AMARM", 51, "AWABW", 533, "AUAUS", 36, "ATAUT", 40
    countries "AZAZE", 31, "BSBHS", 44, "BHBHR", 48, "BDBGD", 50, "BBBRB", 52
    countries "BYBLR", 112, "BEBEL", 56, "BZBLZ", 84, "BJBEN", 204, "BMBMU", 60
    countries "BTBTN", 64, "BOBOL", 68, "BQBES", 535, "BABIH", 70, "BWBWA", 72
    countries "BVBVT", 74, "BRBRA", 76, "IOIOT", 86, "BNBRN", 96, "BGBGR", 100
    countries "BFBFA", 854, "BIBDI", 108, "KHKHM", 116, "CMCMR", 120, "CACAN", 124
    countries "CVCPV", 132, "KYCYM", 136, "CFCAF", 140, "TDTCD", 148, "CLCHL", 152
    countries "CNCHN", 156, "CXCXR", 162, "CCCCK", 166, "COCOL", 170, "KMCOM", 174
    countries "CGCOG", 178, "CDCOD", 180, "CKCOK", 184, "CRCRI", 188, "CICIV", 384
    countries "HRHRV", 191, "CUCUB", 192, "CWCUW", 531, "CYCYP", 196, "CZCZE", 203
    countries "DKDNK", 208, "DJDJI", 262, "DMDMA", 212, "DODOM", 214, "ECECU", 218
    countries "EGEGY", 818, "SVSLV", 222, "GQGNQ", 226, "ERERI", 232, "EEEST", 233
    countries "ETETH", 231, "FKFLK", 238, "FOFRO", 234, "FJFJI", 242, "FIFIN", 246
    countries "FRFRA", 250, "GFGUF", 254, "PFPYF", 258, "TFATF", 260, "GAGAB", 266
    countries "GMGMB", 270, "GEGEO", 268, "DEDEU", 276, "GHGHA", 288, "GIGIB", 292
    countries "GRGRC", 300, "GLGRL", 304, "GDGRD", 308, "GPGLP", 312, "GUGUM", 316
    countries "GTGTM", 320, "GGGGY", 831, "GNGIN", 324, "GWGNB", 624, "GYGUY", 328
    countries "HTHTI", 332, "HMHMD", 334, "VAVAT", 336, "HNHND", 340, "HKHKG", 344
    countries "HUHUN", 348, "ISISL", 352, "ININD", 356, "IDIDN", 360, "IRIRN", 364
    countries "IQIRQ", 368, "IEIRL", 372, "IMIMN", 833, "ILISR", 376, "ITITA", 380
    countries "JMJAM", 388, "JPJPN", 392, "JEJEY", 832, "JOJOR", 400, "KZKAZ", 398
    countries "KEKEN", 404, "KIKIR", 296, "KPPRK", 408, "KRKOR", 410, "KWKWT", 414
    countries "KGKGZ", 417, "LALAO", 418, "LVLVA", 428, "LBLBN", 422, "LSLSO", 426
    countries "LRLBR", 430, "LYLBY", 434, "LILIE", 438, "LTLTU", 440, "LULUX", 442
    countries "MOMAC", 446, "MKMKD", 807, "MGMDG", 450, "MWMWI", 454, "MYMYS", 458
    countries "MVMDV", 462, "MLMLI", 466, "MTMLT", 470, "MHMHL", 584, "MQMTQ", 474
    countries "MRMRT", 478, "MUMUS", 480, "YTMYT", 175, "MXMEX", 484, "FMFSM", 583
    countries "MDMDA", 498, "MCMCO", 492, "MNMNG", 496, "MEMNE", 499, "MSMSR", 500
    countries "MAMAR", 504, "MZMOZ", 508, "MMMMR", 104, "NANAM", 516, "NRNRU", 520
    countries "NPNPL", 524, "NLNLD", 528, "ANANT", 530, "NCNCL", 540, "NZNZL", 554
    countries "NINIC", 558, "NENER", 562, "NGNGA", 566, "NUNIU", 570, "NFNFK", 574
    countries "MPMNP", 580, "NONOR", 578, "OMOMN", 512, "PKPAK", 586, "PWPLW", 585
    countries "PSPSE", 275, "PAPAN", 591, "PGPNG", 598, "PYPRY", 600, "PEPER", 604
    countries "PHPHL", 608, "PNPCN", 612, "PLPOL", 616, "PTPRT", 620, "PRPRI", 630
    countries "QAQAT", 634, "REREU", 638, "ROROU", 642, "RURUS", 643, "RWRWA", 646
    countries "BLBLM", 652, "SHSHN", 654, "KNKNA", 659, "LCLCA", 662, "MFMAF", 663
    countries "PMSPM", 666, "VCVCT", 670, "WSWSM", 882, "SMSMR", 674, "STSTP", 678
    countries "SASAU", 682, "SNSEN", 686, "RSSRB", 688, "SCSYC", 690, "SLSLE", 694
    countries "SGSGP", 702, "SXSXM", 534, "SKSVK", 703, "SISVN", 705, "SBSLB", 90
    countries "SOSOM", 706, "ZAZAF", 710, "GSSGS", 239, "SSSSD", 728, "ESESP", 724
    countries "LKLKA", 144, "SDSDN", 729, "SRSUR", 740, "SJSJM", 744, "SZSWZ", 748
    countries "SESWE", 752, "CHCHE", 756, "SYSYR", 760, "TWTWN", 158, "TJTJK", 762
    countries "TZTZA", 834, "THTHA", 764, "TLTLS", 626, "TGTGO", 768, "TKTKL", 772
    countries "TOTON", 776, "TTTTO", 780, "TNTUN", 788, "TRTUR", 792, "TMTKM", 795
    countries "TCTCA", 796, "TVTUV", 798, "UGUGA", 800, "UAUKR", 804, "AEARE", 784
    countries "GBGBR", 826, "USUSA", 840, "UMUMI", 581, "UYURY", 858, "UZUZB", 860
    countries "VUVUT", 548, "VEVEN", 862, "VNVNM", 704, "VGVGB", 92, "VIVIR", 850
    countries "WFWLF", 876, "EHESH", 732, "YEYEM", 887, "ZMZMB", 894, "ZWZWE", 716
    iso_countries_count equ ($ - iso_countries) / 7

    %macro languages 1-*
    %rep %0
    db 0, 0, %1
    %rotate 1
    %endrep
    %endmacro
iso_languages:
    db "ababkabkaaaaraarafafrafrakakaakasqsqialbamamhamhararaaraanargarg"
    db "hyhyearmasasmasmavavaavaaeaveaveayaycaycayaymaymazazeazeazazjaze"
    db "azazbazebmbambambabakbakeueusbaqbebelbelbnbenbenbhbihbihbibisbis"
    db "bsbosbosbrbrebrebgbulbulmymyaburcacatcatchchachacechechenynyanya"
    db "zhzhochicuchuchucvchvchvkwcorcorcocoscoscrcrecrehrhrvscrcscescze"
    db "dadandandvdivdivnlnlddutdzdzodzoenengengeoepoepoetestesteeeweewe"
    db "fofaofaofjfijfijfifinfinfrfrafrefyfryfryfffulfulgdglaglaglglgglg"
    db "lgluglugkakatgeodedeugerelellgregngrngrngugujgujhthathathahauhau"
    db "hehebhebhzherherhihinhinhohmohmohuhunhunisisliceioidoidoigiboibo"
    db "idindindiainainaieileileiuikuikuikipkipkgaglegleititaitajajpnjpn"
    db "jvjavjavklkalkalknkankankrkaukaukskaskaskkkazkazkmkhmkhmkikikkik"
    db "rwkinkinkykirkirkvkomkomkgkonkonkokorkorkjkuakuakukurkurlolaolao"
    db "lalatlatlvlavlavlilimlimlnlinlinltlitlitlulublublbltzltzmkmkdmac"
    db "mgmlgmlgmlmalmalmsmsamaymtmltmltgvglvglvmimrimaomrmarmarmhmahmah"
    db "momolmolmnmonmonnanaunaunvnavnavndndendenrnblnblngndondonenepnep"
    db "sesmesmenbnobnobnnnnonnononornorocociociojojiojiororioriomormorm"
    db "osossosspipliplipapanpanfafasperplpolpolptporporpspuspusququeque"
    db "rmrohrohroronrumrnrunrunrurusrussmsmosmosgsagsagsasansanscsrdsrd"
    db "srsrpsccsnsnasnaiiiiiiiisdsndsndsisinsinskslksloslslvslvsosomsom"
    db "stsotsotesspaspasusunsunswswaswasssswsswsvsweswetltgltgltytahtah"
    db "tgtgktgktatamtamtttattatteteltelththathabobodtibtitirtirtotonton"
    db "tstsotsotntsntsntrturturtktuktuktwtwitwiuguiguigukukrukrururdurd"
    db "uzuzbuzbvevenvenvivievievovolvolwawlnwlncycymwelwowolwolxhxhoxho"
    db "yiyidyidyoyoryorzazhazhazuzulzul"
    languages "aceace", "achach", "adaada", "adyady", "afhafh", "afaafa", "ainain"
    languages "akkakk", "aleale", "algalg", "altalt", "tuttut", "anpanp", "apaapa"
    languages "arcarc", "arparp", "arnarn", "arwarw", "ruprup", "artart", "astast"
    languages "athath", "ausaus", "mapmap", "awaawa", "agragr", "banban", "batbat"
    languages "balbal", "baibai", "badbad", "bntbnt", "basbas", "btkbtk", "bejbej"
    languages "bembem", "berber", "bhbbhb", "bhobho", "bikbik", "binbin", "bynbyn"
    languages "brxbrx", "brabra", "bugbug", "buabua", "cadcad", "carcar", "caucau"
    languages "cebceb", "celcel", "caicai", "nhnnhn", "smlsml", "chgchg", "cmccmc"
    languages "chrchr", "chychy", "chbchb", "cggcgg", "chnchn", "chpchp", "chocho"
    languages "chkchk", "nwcnwc", "copcop", "musmus", "crpcrp", "cpecpe", "cpfcpf"
    languages "cppcpp", "crhcrh", "cuscus", "dakdak", "dardar", "dayday", "deldel"
    languages "dindin", "dgrdgr", "doidoi", "dradra", "duadua", "dumdum", "dyudyu"
    languages "efiefi", "egyegy", "ekaeka", "elxelx", "enmenm", "angang", "myvmyv"
    languages "ewoewo", "fanfan", "fatfat", "hifhif", "filfil", "fiufiu", "fonfon"
    languages "frmfrm", "frofro", "frrfrr", "frsfrs", "furfur", "gangan", "gbmgbm"
    languages "gaygay", "gaagaa", "gbagba", "gezgez", "gmhgmh", "gohgoh", "gemgem"
    languages "gswgsw", "glkglk", "gilgil", "gongon", "gorgor", "gotgot", "grbgrb"
    languages "grcgrc", "gwigwi", "haihai", "hakhak", "hawhaw", "hilhil", "himhim"
    languages "hithit", "hmnhmn", "czhczh", "huphup", "ibaiba", "ijoijo", "iloilo"
    languages "smnsmn", "incinc", "ineine", "inhinh", "iraira", "mgamga", "sgasga"
    languages "iroiro", "cjycjy", "jrbjrb", "jprjpr", "kbdkbd", "kabkab", "kackac"
    languages "xalxal", "kamkam", "kaakaa", "krckrc", "mjwmjw", "krlkrl", "karkar"
    languages "csbcsb", "kawkaw", "khakha", "khikhi", "khokho", "kmbkmb", "tlhtlh"
    languages "kokkok", "koskos", "kpekpe", "krokro", "kumkum", "krukru", "kutkut"
    languages "ladlad", "lahlah", "lamlam", "lezlez", "lijlij", "lzhlzh", "jbojbo"
    languages "ndsnds", "dsbdsb", "lozloz", "lualua", "luilui", "smjsmj", "lunlun"
    languages "luoluo", "luslus", "madmad", "magmag", "maimai", "makmak", "mncmnc"
    languages "cmncmn", "mdrmdr", "manman", "mnimni", "mnomno", "chmchm", "mwrmwr"
    languages "masmas", "mfemfe", "mynmyn", "mhrmhr", "menmen", "micmic", "miqmiq"
    languages "minmin", "mnpmnp", "cdocdo", "nannan", "czoczo", "mwlmwl", "mismis"
    languages "mohmoh", "mdfmdf", "mnwmnw", "mkhmkh", "lollol", "aryary", "mosmos"
    languages "mulmul", "munmun", "nahnah", "napnap", "newnew", "niania", "nicnic"
    languages "ssassa", "niuniu", "nqonqo", "nognog", "nonnon", "nainai", "nsonso"
    languages "nubnub", "nymnym", "nynnyn", "nyonyo", "nzinzi", "osaosa", "otooto"
    languages "palpal", "paupau", "pampam", "pagpag", "pappap", "paapaa", "peopeo"
    languages "phiphi", "phnphn", "ponpon", "prapra", "propro", "cpxcpx", "quzquz"
    languages "rajraj", "raprap", "rarrar", "rifrif", "roaroa", "romrom", "ssyssy"
    languages "sgssgs", "salsal", "samsam", "smismi", "sadsad", "satsat", "sassas"
    languages "scosco", "selsel", "semsem", "srrsrr", "shnshn", "shsshs", "scnscn"
    languages "sidsid", "sgnsgn", "blabla", "szlszl", "sitsit", "siosio", "smssms"
    languages "denden", "slasla", "sogsog", "sonson", "snksnk", "ckbckb", "wenwen"
    languages "saisai", "smasma", "srnsrn", "zghzgh", "suksuk", "suxsux", "sussus"
    languages "sycsyc", "syrsyr", "taitai", "tzltzl", "tmhtmh", "terter", "tettet"
    languages "thethe", "tigtig", "temtem", "tivtiv", "tlitli", "tpitpi", "tkltkl"
    languages "toktok", "togtog", "tsitsi", "tcytcy", "tumtum", "tuptup", "otaota"
    languages "tvltvl", "tyvtyv", "udmudm", "ugauga", "umbumb", "unmunm", "undund"
    languages "hsbhsb", "vaivai", "votvot", "wakwak", "waewae", "walwal", "warwar"
    languages "waswas", "wuuwuu", "hsnhsn", "sahsah", "yaoyao", "yuwyuw", "yapyap"
    languages "yueyue", "ypkypk", "zndznd", "zapzap", "zenzen", "zunzun", "zzazza"
    db 0, 0, "hne", 0, 0, 0
    iso_languages_count equ ($ - iso_languages) / 8

    %endif
