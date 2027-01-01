# Homelab: Windows-Domäne mit Active Directory

Eine virtuelle Firmen-IT, aufgebaut von Grund auf: Windows Server 2025 als Domain Controller mit Active Directory, DNS und DHCP, ein Windows-11-Client in der Domäne, Gruppenrichtlinien und ein PowerShell-Skript für das automatische Anlegen neuer Mitarbeiter.

Ziel des Projekts ist es, die typischen Aufgaben im IT-Support und in der Systemadministration praktisch zu üben: Benutzer und Rechte verwalten, Richtlinien verteilen, Fehler finden und Abläufe automatisieren.

---

## Inhalt

- [Technik](#technik)
- [Netzwerkplan](#netzwerkplan)
- [Active-Directory-Struktur](#active-directory-struktur)
- [Umgesetzte Funktionen](#umgesetzte-funktionen)
- [Gruppenrichtlinien (GPOs)](#gruppenrichtlinien-gpos)
- [PowerShell-Onboarding-Skript](#powershell-onboarding-skript)
- [Gelöste Probleme](#gelöste-probleme)
- [Screenshots](#screenshots)
- [Was ich gelernt habe](#was-ich-gelernt-habe)

---

## Technik

| Bereich | Eingesetzt |
|---|---|
| Virtualisierung | Oracle VirtualBox 7.2 |
| Server | Windows Server 2025 Standard (Desktop Experience) |
| Client | Windows 11 Enterprise |
| Dienste | Active Directory Domain Services, DNS, DHCP |
| Verwaltung | Server-Manager, Active Directory Users and Computers, Group Policy Management, DHCP-Konsole |
| Automatisierung | PowerShell 5.1 mit ActiveDirectory-Modul |
| Host | AMD Ryzen 7 5800X, 16 GB RAM |

---

## Netzwerkplan

```mermaid
flowchart LR
    Internet((Internet))
    subgraph Host["Host-PC (VirtualBox)"]
        NAT["NAT-Adapter<br/>10.0.2.15<br/>(nur für Updates, sonst deaktiviert)"]
        subgraph LAB["Internes Netzwerk LAB – 192.168.10.0/24"]
            DC01["DC01<br/>Windows Server 2025<br/>192.168.10.10 (fest)<br/>AD DS · DNS · DHCP"]
            CLIENT01["CLIENT01<br/>Windows 11 Enterprise<br/>192.168.10.100 (per DHCP)"]
        end
    end
    Internet --- NAT --- DC01
    DC01 --- CLIENT01
```

| Gerät | Rolle | IP-Adresse | DNS |
|---|---|---|---|
| DC01 | Domain Controller, DNS, DHCP | 192.168.10.10 (statisch) | 127.0.0.1 |
| CLIENT01 | Arbeitsplatz-PC | 192.168.10.100 (DHCP) | 192.168.10.10 |

**IP-Plan:** `.1–.99` für Geräte mit fester Adresse (Server, Drucker), `.100–.200` für den DHCP-Bereich.

---

## Active-Directory-Struktur

Domäne: **firma.local**

```
firma.local
└── Firma
    ├── Buchhaltung   → Benutzer + Gruppe GG_Buchhaltung
    ├── Vertrieb      → Benutzer + Gruppe GG_Vertrieb
    ├── IT            → Benutzer + Gruppe GG_IT
    └── Clients       → Computerkonto CLIENT01
```

- Jede Abteilung hat eine eigene **OU**, damit Gruppenrichtlinien gezielt pro Abteilung greifen.
- Rechte werden über **globale Sicherheitsgruppen** vergeben, nie direkt an einzelne Benutzer.
- Neue PCs werden aus dem Standardcontainer `Computers` in die OU `Clients` verschoben, weil sich an Container keine GPOs binden lassen.

---

## Umgesetzte Funktionen

**Server und Netzwerk**
- Windows Server 2025 in VirtualBox installiert, zwei Netzwerkadapter (NAT und internes Netz)
- Feste IP-Adresse, Domäne `firma.local` mit neuem Forest gegründet
- DHCP-Bereich `192.168.10.100–200` mit Optionen für DNS-Server und Domänennamen

**Benutzer und Rechte**
- OUs, Benutzer und globale Sicherheitsgruppen angelegt
- Freigaben `\\DC01\Buchhaltung` und `\\DC01\Vertrieb`
- Rechte nach dem **Prinzip der geringsten Rechte**: Freigabe für alle, eigentliche Sperre über NTFS (nur die jeweilige Abteilungsgruppe mit *Ändern*)
- Geprüft mit *Effektiver Zugriff* und einem echten Anmeldetest: Buchhaltung hat Zugriff, Vertrieb erhält „Zugriff verweigert“

**Client**
- Windows-11-Client der Domäne hinzugefügt und in die OU `Clients` verschoben
- Umstellung von fester IP auf DHCP

**Support-Aufgaben geübt**
- Passwort zurücksetzen, Konto sperren/entsperren, Konto deaktivieren
- Entsperren auch per PowerShell (`Search-ADAccount -LockedOut`, `Unlock-ADAccount`)
- Kontrolle angewendeter Richtlinien mit `gpresult /r`

---

## Gruppenrichtlinien (GPOs)

| GPO | Verknüpft mit | Typ | Wirkung |
|---|---|---|---|
| Laufwerk B Buchhaltung | OU Buchhaltung | Benutzer | Netzlaufwerk `B:` → `\\DC01\Buchhaltung` |
| Laufwerk V Vertrieb | OU Vertrieb | Benutzer | Netzlaufwerk `V:` → `\\DC01\Vertrieb` |
| Hintergrundbild Firma | OU Firma | Benutzer | Einheitliches Hintergrundbild für alle Abteilungen (Vererbung) |
| Sicherheit Clients | OU Clients | Computer | Bildschirmsperre nach 10 Minuten, USB-Speicher gesperrt |
| Default Domain Policy | Domäne | Computer | Kennwort mind. 12 Zeichen mit Komplexität, Historie 24, max. 180 Tage; Kontosperre nach 5 Fehlversuchen für 15 Minuten |

Kennwort- und Sperrrichtlinien wirken für Domänenkonten nur auf Domänenebene, deshalb liegen sie in der Default Domain Policy.

---

## PowerShell-Onboarding-Skript

[`skripte/Onboarding.ps1`](skripte/Onboarding.ps1) legt neue Mitarbeiter automatisch aus einer CSV-Datei an.

**Eingabe** ([`skripte/mitarbeiter.csv`](skripte/mitarbeiter.csv)):

```csv
Vorname;Nachname;Abteilung
Anna;Schmidt;Buchhaltung
Lukas;Müller;Vertrieb
```

**Was das Skript für jeden Eintrag macht:**

1. Benutzernamen bilden (`vorname.nachname`, Umlaute werden ersetzt: Müller → `mueller`)
2. Prüfen, ob der Benutzer schon existiert (dann überspringen, keine Duplikate)
3. Prüfen, ob die OU der Abteilung existiert
4. Gruppe `GG_<Abteilung>` anlegen, falls sie fehlt
5. Benutzer mit zufälligem Startpasswort anlegen, das beim ersten Login geändert werden muss
6. Benutzer in die Abteilungsgruppe aufnehmen
7. Ergebnisliste als CSV speichern

**Aufruf:**

```powershell
# Testlauf: zeigt nur an, was passieren würde
.\Onboarding.ps1 -CsvPath .\mitarbeiter.csv -WhatIf

# Wirklich anlegen
.\Onboarding.ps1 -CsvPath .\mitarbeiter.csv
```

Durch die Verknüpfung mit den GPOs bekommt ein neuer Mitarbeiter der Buchhaltung beim ersten Login automatisch Laufwerk `B:` und das Firmen-Hintergrundbild, ohne weitere Handarbeit.

---

## Gelöste Probleme

Bei jedem Projekt geht etwas schief. Diese Fehler habe ich selbst analysiert und behoben:

**1. VM extrem langsam („Schildkröten-Modus“)**
Die Windows-Installation hing fast eine Stunde bei 21 %. Im VirtualBox-Log stand, dass AMD-V nicht verfügbar war, weil Hyper-V aktiv war.
*Lösung:* SVM im BIOS aktiviert, Hyper-V und die Windows-Hypervisor-Plattform deaktiviert, `bcdedit /set hypervisorlaunchtype off`.

**2. Domänenbeitritt mal ja, mal nein (DNS mit zwei Netzwerkkarten)**
`nslookup firma.local` lieferte neben `192.168.10.10` auch die NAT-Adresse `10.0.2.15`, die der Client nicht erreichen kann.
*Lösung:* DNS-Registrierung auf dem NAT-Adapter abgeschaltet, DNS-Server nur auf die LAB-Schnittstelle gebunden, falschen A-Eintrag gelöscht, NAT-Adapter deaktiviert, Cache geleert.
*Erkenntnis:* Ein Domain Controller sollte nur eine Netzwerkkarte haben.

**3. DHCP verteilte den falschen DNS-Server**
Der Assistent schlug `10.0.2.15` als DNS vor, weil der NAT-Adapter nach einem Snapshot wieder aktiv war.
*Lösung:* Bereichsoption 006 auf `192.168.10.10` korrigiert, NAT-Adapter erneut deaktiviert.

**4. VM nach Snapshot-Fehler „nicht zugreifbar“**
Ein Wiederherstellen bei laufender VM schlug fehl und hinterließ in der Konfigurationsdatei einen Verweis auf eine nicht existierende Festplatten-Datei.
*Lösung:* Fehlermeldung und `DC01.vbox` analysiert, den falschen Festplatten-Verweis durch den richtigen ersetzt. Alle Daten blieben erhalten.
*Erkenntnis:* Snapshots nur bei ausgeschalteter VM wiederherstellen, und ein Snapshot ersetzt kein Backup.

**5. Skript wurde nicht ausgeführt**
PowerShell blockierte das heruntergeladene Skript wegen der Ausführungsrichtlinie.
*Lösung:* `Unblock-File` für genau diese Datei statt die Richtlinie global zu lockern.

---

## Screenshots

| | |
|---|---|
| Server-Manager mit AD DS, DNS, DHCP | ![Server-Manager](screenshots/01-server-manager.png) |
| OU-Struktur in Active Directory | ![AD-Struktur](screenshots/02-ad-struktur.png) |
| NTFS-Rechte und effektiver Zugriff | ![NTFS-Rechte](screenshots/03-ntfs-rechte.png) |
| „Zugriff verweigert“ für den Vertrieb | ![Zugriff verweigert](screenshots/04-zugriff-verweigert.png) |
| GPO-Übersicht | ![GPOs](screenshots/05-gpo-uebersicht.png) |
| `gpresult /r` auf dem Client | ![gpresult](screenshots/06-gpresult.png) |
| DHCP: Client erhält Adresse | ![DHCP](screenshots/07-dhcp.png) |
| Onboarding-Skript im Einsatz | ![Onboarding](screenshots/08-onboarding-skript.png) |

---

## Was ich gelernt habe

- Aufbau einer Windows-Domäne von der Installation bis zum produktiven Betrieb
- Zusammenspiel von OUs, Gruppen, NTFS-Rechten und Gruppenrichtlinien
- Unterschied zwischen Benutzer- und Computerrichtlinien und wo welche GPO verknüpft werden muss
- Strukturierte Fehlersuche mit `nslookup`, `ipconfig`, `gpresult` und Logdateien
- Warum DNS die Grundlage von Active Directory ist
- Automatisierung wiederkehrender Aufgaben mit PowerShell, inklusive Testlauf mit `-WhatIf`
- Snapshots sicher nutzen und warum zusätzlich echte Backups nötig sind

---

**Fawaz Almbaied Bairoti** · Fachinformatiker (IHK)
