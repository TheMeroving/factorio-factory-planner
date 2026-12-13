# Precise Planner (Factorio 2.1)

Pianificatore di produzione con due modalità.

- **Domanda**: prodotti richiesti in pezzi/min → macchine necessarie (nodi condivisi
  sommati) e materie prime.
- **Risorse**: risorse disponibili al minuto + prodotti con percentuale → produzione
  massima nel rapporto richiesto, in pezzi interi al minuto, con colli di bottiglia e avanzi.

Si apre con `Ctrl+Shift+P` o dalla barra delle scorciatoie.

## Regole della modalità Risorse

- Un ingrediente nella lista è una foglia; se si costruisce per intero da quello che
  c'è in lista si espande; altrimenti viene aggiunto in lista con `??` (lui, non i suoi
  componenti). I prodotti richiesti si espandono sempre.
- Le voci aggiunte in automatico si ricalcolano a ogni modifica; la portata inserita
  viene ricordata. Calcola non procede finché c'è un `??`.
- Percentuali vuote = automatiche: si dividono in parti uguali il resto fino a 100.
- Fase 1: LP che massimizza la produzione totale nel rapporto esatto.
  Fase 2: arrotonda per difetto i pezzi/min e ricalcola le macchine.

## Struttura

```
scripts/lp.lua       simplex a due fasi (regola di Bland), variabili per nome
scripts/model.lua    grafo item <-> ricette dai prototipi (chiavi "item/x", "fluid/y")
scripts/planner.lua  frontiera, allineamento lista risorse, modalità 1 e 2
scripts/gui.lua      finestra a schede
tests/run.lua        test della logica fuori dal gioco
```

## Sviluppo

```bash
luajit tests/run.lua
```

Per provarlo nel gioco, collegare la cartella nei mod:

```bash
ln -s ~/src/factorio-planner "$HOME/Library/Application Support/factorio/mods/precise-planner"
```

## Limiti della v0.1

- Macchina: la più lenta per categoria; clic sull'icona nei risultati per passare alla successiva.
- Nessun modulo, beacon, qualità o bonus di produttività.
- Una sola ricetta per item (quella di default); manca la scelta dalla GUI.
- Risultati in lista piatta; la vista ad albero (foresta) è da fare.
- Materie prime trattate come foglie (minerali, petrolio, acqua): nessuna trivella o pompa.

### Collaudo della GUI nel gioco

`tests/pp-guitest/` è un mod di prova che apre la finestra vera, simula i clic chiamando i
gestori di eventi e salva screenshot in `script-output/ppgui/`. Si usa con una cartella mod
separata che contiene un link a questo mod e a `pp-guitest`:
`factorio --mod-directory <cartella> --create test.zip`, poi `--load-game test.zip`.
