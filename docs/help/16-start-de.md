---
title: "MuseTerm auf dem Mac installieren und SSH einrichten"
nav: "Deutsch"
order: 1.002
description: "Installieren Sie MuseTerm ab macOS 13, legen Sie einen SSH-Zugang an und prüfen Sie den Fingerabdruck des Servers vor der ersten Anmeldung."
---

## Installation mit Homebrew oder per Download

Wenn Sie Homebrew nutzen, installieren Sie MuseTerm über das [offizielle Tap](https://github.com/niuwoai/homebrew-tap).

    brew install --cask niuwoai/tap/museterm

Alternativ laden Sie [MuseTerm 1.298.0-rc1 für macOS](https://img.niuwoai.com/mac-apps/MuseTerm-1.298.0-rc1.dmg) herunter. Öffnen Sie das Disk-Image und ziehen Sie die App in den Ordner „Programme“. Starten Sie MuseTerm von dort. Falls macOS die App nicht verifizieren kann, brechen Sie den Vorgang ab und prüfen Sie die Downloadquelle.

Mit **Allow and send** am unteren Fensterrand stimmen Sie einer einmaligen Installationszählung zu. Bei **Don’t send** oder ohne Auswahl wird nichts gesendet. Detaillierte Nutzungsstatistiken erfordern eine separate Zustimmung.

Geben Sie im ersten Tab `pwd` ein und drücken Sie die Eingabetaste. Sie sehen den aktuellen Ordner. Für diese lokale Shell brauchen Sie weder einen Server noch ein KI-Konto.

## Eine SSH-Verbindung aufbauen

1. Öffnen Sie **SSH Hosts** in der Seitenleiste und wählen Sie **Add host**. Die Bezeichnungen beziehen sich auf die englische Oberfläche.
2. Tragen Sie Hostname, Port und Benutzername ein. Wählen Sie die vereinbarte Anmeldemethode. Vorhandene Einträge können Sie auch [aus Ihrer SSH-Konfiguration importieren](05-ssh-config.md).
3. Speichern Sie das Profil und wählen Sie **Connect**. Vergleichen Sie den Fingerabdruck des Hostschlüssels mit dem Wert, den Sie über einen unabhängigen Kanal von der Administration erhalten haben. Brechen Sie bei einer Abweichung ab.
4. Prüfen Sie das Ziel mit `hostname`. Beenden Sie die Sitzung mit `exit`.

## Wenn die Anmeldung fehlschlägt

- Bei **Timeout** prüfen Sie VPN, Adresse und Port.
- Bei **Permission denied** kontrollieren Sie den Benutzernamen und den ausgewählten Schlüssel.
- Hat sich der Hostschlüssel geändert, lassen Sie die Änderung zuerst bestätigen. Löschen Sie den gespeicherten Schlüssel nicht auf Verdacht.

## Terminal mit einem Programmierassistenten verwenden

Die englischen Anleitungen für [Claude Code](07-claude-code.md) und [Codex](10-codex.md) zeigen, wie Sie zuerst den Lesezugriff in einem leeren Tab testen. Erlauben Sie die Eingabe nur einem vertrauenswürdigen Client. Wenn Sie die Tastatur wieder übernehmen, kann der letzte Befehl weiterlaufen. Prüfen Sie vor der nächsten Eingabe die Ausgabe.
