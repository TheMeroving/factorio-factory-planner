# Precise Planner

[English](README.md) · **Italiano**

Mod per **Factorio 2.1** che calcola le macchine necessarie per una produzione, in due modi:

- **Domanda**: dici quanti pezzi al minuto vuoi e ottieni macchine, ingredienti e materie prime.
- **Risorse**: dici quanto materiale hai al minuto e in che percentuali vuoi dividerlo tra i
  prodotti, e ottieni la produzione massima possibile con le macchine che servono.

![Modalità Risorse con macchine intere](docs/screenshots/risorse-macchine-intere.png)

## Funzionalità

- **Una tabella per ricetta**, dai prodotti finali verso le materie prime: macchine (numero intero,
  valore esatto e utilizzo), prodotti e ingredienti al minuto, energia elettrica, inquinamento.
  L'intestazione resta fissa mentre si scorre.
- **Intermedi condivisi sommati**: se gli ingranaggi servono sia come prodotto sia per le fiale,
  compaiono in una sola riga con la quantità totale.
- **Combustibile come ingrediente vero**: le fornaci a pietra e d'acciaio consumano carbone, che
  entra nei conti come qualsiasi altro ingrediente.
- **Risorse mancanti segnalate**: nella modalità Risorse, se un ingrediente non è in lista e non
  si può costruire con quello che c'è, il mod lo aggiunge con `??` e aspetta la sua portata.
- **Percentuali**: un campo vuoto è automatico (con due prodotti e un 70%, l'altro prende il 30%).
  Il sommario mostra richiesto → ottenuto, l'uso di ogni risorsa e il collo di bottiglia.
- **Macchine intere**: opzione della modalità Risorse. Ogni ricetta ha un numero intero di
  macchine e quelle dei prodotti lavorano al 100%, quindi il rapporto lo garantisce l'impianto
  senza splitter. Quelle degli intermedi possono rallentare senza alterarlo.
- **Cambio macchina**: un clic sull'icona della macchina nella tabella passa alla successiva della
  stessa categoria (Assembler 1 → 2 → 3, fornace a pietra → elettrica → d'acciaio).

![Modalità Risorse 70/30](docs/screenshots/risorse-70-30.png)

![Modalità Domanda](docs/screenshots/domanda.png)

## Installazione

Il mod non è ancora sul portale. Per provarlo, copia o collega la cartella del repository nella
cartella dei mod con il nome `precise-planner`.

macOS:

```bash
ln -s /percorso/del/repository "$HOME/Library/Application Support/factorio/mods/precise-planner"
```

Windows: `%APPDATA%\Factorio\mods\precise-planner` · Linux: `~/.factorio/mods/precise-planner`

Si apre con **Ctrl + Shift + P** (su Mac il tasto Control) o con l'icona nella barra delle
scorciatoie.

## Uso

**Domanda.** Scegli un prodotto nel riquadro vuoto, scrivi i pezzi al minuto e premi Calcola.
Puoi aggiungere quanti prodotti vuoi: le macchine in comune vengono sommate.

**Risorse.**
1. Scegli i prodotti da realizzare. Lascia vuota la percentuale per dividerla in parti uguali,
   oppure scrivila.
2. Le risorse che servono e non si possono costruire con la lista compaiono da sole con `??`
   (riquadro giallo): scrivi quanto ne produci al minuto. Puoi anche aggiungerne a mano.
3. Premi Calcola. Spunta **Macchine intere** se vuoi un impianto che mantenga il rapporto da solo.

## Come funziona

Le ricette formano un **grafo bipartito** item ↔ ricette, letto dai prototipi del gioco (sono
escluse le ricette di riciclo e dei barili). Non è un albero: gli intermedi sono condivisi e ci
possono essere sottoprodotti e cicli.

Il calcolo è **programmazione lineare**: una variabile per ricetta (il numero di macchine) e un
vincolo di bilancio per ogni item. Il risolutore è un simplex a due fasi scritto in Lua, con un
branch-and-bound per l'opzione macchine intere.

- **Domanda**: si cerca la produzione richiesta minimizzando le materie prime.
- **Risorse**: si massimizza la produzione totale nel rapporto richiesto, con il consumo di ogni
  risorsa limitato alla portata indicata; poi si arrotonda a pezzi interi al minuto.
- **Macchine intere**: si massimizza la produzione meno due volte lo scostamento dalle
  percentuali, con macchine intere e quelle dei prodotti a piena velocità.

**Regola delle risorse mancanti.** Per ogni ingrediente X: se è in lista si usa la sua portata;
se si costruisce interamente da quello che c'è in lista si espande; altrimenti si propone X
stesso con `??`, non i suoi componenti. I prodotti richiesti si espandono sempre. Il
combustibile non conta per decidere se un item è costruibile: se manca viene chiesto lui.

## Limiti attuali

- Niente moduli, beacon, qualità o bonus di produttività.
- Una sola ricetta per item (la principale); la scelta di ricette alternative non c'è ancora.
- Le materie prime (minerali, petrolio, acqua) sono foglie: niente trivelle né pompe.
- Con l'opzione macchine intere la ricerca si ferma dopo 400 nodi; in quel caso il sommario
  avverte che la soluzione potrebbe non essere la migliore.

## Sviluppo

```
scripts/lp.lua       simplex a due fasi e branch-and-bound
scripts/model.lua    grafo dai prototipi: ricette, macchine, energia, combustibile
scripts/planner.lua  regola delle risorse mancanti, modalità Domanda e Risorse
scripts/gui.lua      finestra a schede
tests/run.lua        test della logica fuori dal gioco
tests/pp-guitest/    mod di collaudo della GUI nel gioco
```

Test della logica (servono `luajit` o Lua 5.2):

```bash
luajit tests/run.lua
```

Collaudo della GUI nel gioco: `tests/pp-guitest/` è un mod che apre la finestra vera, simula i
clic chiamando i gestori di eventi e salva screenshot in `script-output/ppgui/`. Si usa con una
cartella mod separata che contiene un collegamento a questo mod e a `pp-guitest`:

```bash
factorio --mod-directory <cartella> --create test.zip
factorio --mod-directory <cartella> --load-game test.zip
```

## Licenza

MIT, vedi [LICENSE](LICENSE).
