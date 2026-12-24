/// Mots courants du générateur de phrases. Liste reprise de Devox.
enum WordList {
    static let french: [String] = Array(Set("""
    abeille abricot acier agneau aigle ajonc album algue amande ambre ancre animal anneau arbre argile armure atelier \
    atlas aube aurore automne avion avocat azur bagage baleine balcon bambou banane banquise barque basilic bateau \
    berger beurre biscuit bison blason bleuet bocal boisson bonnet bosquet bouclier bougie boulanger boussole branche \
    brebis brique brise bronze brume buisson bureau cabane cactus cahier caillou calme camion canal canard cannelle \
    canyon carafe carotte carreau cascade casque castor cerise cerf chaise chalet chameau chandelle chapeau charbon \
    chardon chemin chene cheval chocolat cigale citron clairon clavier clocher cobalt cocotier colline colombe comete \
    compas concert copain coquille corail corbeau corde cosmos coton coude couleur courbe crayon crevette cristal \
    crocus cuivre cygne dauphin dentelle desert diamant domino dragon dune ecaille echelle eclair ecluse ecorce \
    ecureuil elan emeraude encrier epice epingle erable escargot etable etang etoile fable facade faisan falaise \
    faucon fenouil ferme fermier feuille figue filet flamme fleuve flocon flute fontaine forge fougere fourmi fraise \
    framboise fregate fromage fusain galaxie galet garage gazelle genou geyser gibier girafe givre glacier globe \
    gondole gorille goudron grange granit grenier grillon grotte guepard guitare hameau hamster haricot harpe hermine \
    herisson hibou hiver homard horizon horloge huile iguane iris ivoire jaguar jardin jasmin jonquille journal jumelle \
    jungle kayak kiwi koala lagune laiton lama lanterne lavande legume lentille levain lezard lichen lierre lilas \
    limace limonade linge lionne livre loutre lucarne lumiere lune lutin lynx machine magnolia maison mangue manteau \
    marbre marin marmotte marron martinet masque matelot melodie melon menthe mercure merle meteore miel mimosa minute \
    miroir moineau montagne montre mosaique mouette moulin mousse muguet murier musique myrtille nacre narval navire \
    nectar neige nenuphar noisette nomade nuage oasis ocean olive ombre opale orage orange orchidee orge origan orme \
    ortie osier otarie ourson outil paille palmier panda panier papaye papier papillon parfum passerelle pastel patate \
    pavot peche peinture pelican perle persil phare phoque piano pierre pigeon pinceau pingouin pinson pirate pivoine \
    planete plaine platane plume poire poivre poney porte potier poulain prairie prisme prune puma puzzle pyramide \
    quartz quille radeau radis raisin rameau raquette reglisse renard requin riviere rizière robot rocher romarin ronce \
    roseau rosee rouge route ruban rubis ruche ruisseau sable safran salade sapin sardine saturne saule saumon savane \
    savon sentier serpent sillon sirop soleil sorbet souris spirale statue sureau tabouret talisman tambour tapis \
    tarte taureau temple terrasse theatre thym tigre tilleul tisane toiture tomate tonneau topaze torrent tortue toucan \
    tournesol tracteur trefle tresor triton trompette truffe tulipe tunnel turbine turquoise vague vallee vanille \
    vautour velours verger verger verre vignoble village violette violon voilier volcan voyage wagon yaourt zebre zenith
    """.folding(options: .diacriticInsensitive, locale: nil).split(separator: " ").map(String.init))).sorted()
}
