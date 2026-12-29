---
name: shape-ticket
description: Passe un ticket front par /impeccable shape, réécrit son body avec le brief confirmé et le passe en ready-for-agent.
disable-model-invocation: true
argument-hint: "<url ou numéro du ticket>"
---

# Shape ticket

1. Lis le ticket (body, commentaires, labels) avec les commandes de `docs/agents/issue-tracker.md`.
   Fini quand tu peux dire la demande en une phrase.
2. Lance `impeccable` en mode `shape`, avec le ticket comme point de départ de l'interview.
   Fini quand j'ai confirmé le brief explicitement.
3. Réécris le body, dans cet ordre :
   - Contexte : celui du body d'origine, gardé.
   - Décisions : chaque choix tranché pendant l'interview, avec sa raison.
   - Ce qui change : le brief, une sous-section par sujet.
   - Ordre de travail : le prefactoring d'abord, s'il y en a.
   - Hors périmètre.
   - Critères d'acceptation : cases à cocher, chacune vérifiable seule, avec la porte du repo à la fin.

   Fini quand chaque critère du body d'origine est dans le nouveau body, ou listé comme abandonné
   avec sa raison. Montre le body avant de l'écrire. Le brief va dans le body, jamais en commentaire.
4. Passe le ticket de needs-triage à ready-for-agent, avec les noms de labels de
   `docs/agents/triage-labels.md`. Fini quand le ticket relu porte ces labels.
