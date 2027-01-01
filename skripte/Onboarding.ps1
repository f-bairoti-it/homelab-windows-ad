<#
.SYNOPSIS
    Legt neue Mitarbeiter aus einer CSV-Datei automatisch in Active Directory an.

.DESCRIPTION
    Für jede Zeile der CSV-Datei (Vorname;Nachname;Abteilung) macht das Skript:
      1. Benutzernamen bilden (vorname.nachname, Umlaute werden ersetzt)
      2. Prüfen, ob der Benutzer schon existiert (dann überspringen)
      3. Prüfen, ob die OU der Abteilung existiert (sonst Fehler)
      4. Gruppe GG_<Abteilung> anlegen, falls sie fehlt
      5. Benutzer mit zufälligem Startpasswort anlegen
         (muss beim ersten Login geändert werden)
      6. Benutzer in die Abteilungsgruppe aufnehmen
    Am Ende wird eine Ergebnisliste als CSV gespeichert.

.PARAMETER CsvPath
    Pfad zur CSV-Datei mit den neuen Mitarbeitern.

.EXAMPLE
    .\Onboarding.ps1 -CsvPath .\mitarbeiter.csv -WhatIf
    Testlauf: zeigt nur an, was passieren würde, ändert nichts.

.EXAMPLE
    .\Onboarding.ps1 -CsvPath .\mitarbeiter.csv
    Legt die Mitarbeiter wirklich an.

.NOTES
    Autor:  Fawaz Almbaied Bairoti
    Umgebung: Homelab, Windows Server 2025, Domäne firma.local
#>

[CmdletBinding(SupportsShouldProcess)]
param(
    [Parameter(Mandatory)]
    [string]$CsvPath,

    [string]$Domain       = "firma.local",
    [string]$BasisOU      = "OU=Firma,DC=firma,DC=local",
    [string]$ErgebnisPfad = ".\Onboarding-Ergebnis.csv"
)

Import-Module ActiveDirectory -ErrorAction Stop

# --- Hilfsfunktionen ---------------------------------------------------------

# Macht aus "Müller" -> "mueller" (nur Kleinbuchstaben, Zahlen und Bindestrich)
function Convert-Umlaute {
    param([string]$Text)
    $Text = $Text.ToLower()
    $ersetzungen = @{ 'ä' = 'ae'; 'ö' = 'oe'; 'ü' = 'ue'; 'ß' = 'ss' }
    foreach ($zeichen in $ersetzungen.Keys) {
        $Text = $Text.Replace($zeichen, $ersetzungen[$zeichen])
    }
    return ($Text -replace '[^a-z0-9\-]', '')
}

# Erzeugt ein Startpasswort, das die Kennwortrichtlinie erfüllt
# (mind. je ein Groß-, Kleinbuchstabe, eine Zahl und ein Sonderzeichen)
function New-Startpasswort {
    param([int]$Laenge = 14)
    $gross  = 'ABCDEFGHJKLMNPQRSTUVWXYZ'
    $klein  = 'abcdefghijkmnopqrstuvwxyz'
    $zahlen = '23456789'
    $sonder = '!$%&*?+-'
    $alle   = $gross + $klein + $zahlen + $sonder

    $zeichen  = @(
        $gross[(Get-Random -Maximum $gross.Length)]
        $klein[(Get-Random -Maximum $klein.Length)]
        $zahlen[(Get-Random -Maximum $zahlen.Length)]
        $sonder[(Get-Random -Maximum $sonder.Length)]
    )
    $zeichen += 1..($Laenge - 4) | ForEach-Object { $alle[(Get-Random -Maximum $alle.Length)] }

    # Reihenfolge mischen
    return -join ($zeichen | Sort-Object { Get-Random })
}

# --- Hauptteil ---------------------------------------------------------------

if (-not (Test-Path $CsvPath)) {
    throw "CSV-Datei nicht gefunden: $CsvPath"
}

$mitarbeiter = Import-Csv -Path $CsvPath -Delimiter ';' -Encoding UTF8
Write-Host "$($mitarbeiter.Count) Mitarbeiter in der Liste gefunden." -ForegroundColor Cyan

$ergebnis = foreach ($m in $mitarbeiter) {

    $vorname    = $m.Vorname.Trim()
    $nachname   = $m.Nachname.Trim()
    $abteilung  = $m.Abteilung.Trim()
    $anzeige    = "$vorname $nachname"

    # Benutzername bilden (max. 20 Zeichen wegen "pre-Windows 2000"-Name)
    $sam = "{0}.{1}" -f (Convert-Umlaute $vorname), (Convert-Umlaute $nachname)
    if ($sam.Length -gt 20) { $sam = $sam.Substring(0, 20) }

    $upn    = "$sam@$Domain"
    $ou     = "OU=$abteilung,$BasisOU"
    $gruppe = "GG_$abteilung"

    $eintrag = [pscustomobject]@{
        Name          = $anzeige
        Abteilung     = $abteilung
        Benutzername  = $upn
        Startpasswort = ''
        Status        = ''
    }

    # 1. Existiert der Benutzer schon?
    if (Get-ADUser -Filter "SamAccountName -eq '$sam'") {
        Write-Warning "$anzeige ($sam) existiert bereits - übersprungen."
        $eintrag.Status = 'Übersprungen: existiert bereits'
        $eintrag
        continue
    }

    # 2. Gibt es die OU der Abteilung?
    if (-not (Get-ADOrganizationalUnit -Filter "DistinguishedName -eq '$ou'")) {
        Write-Warning "OU '$abteilung' nicht gefunden - $anzeige übersprungen."
        $eintrag.Status = "Fehler: OU $abteilung fehlt"
        $eintrag
        continue
    }

    # 3. Abteilungsgruppe anlegen, falls sie fehlt
    if (-not (Get-ADGroup -Filter "Name -eq '$gruppe'")) {
        if ($PSCmdlet.ShouldProcess($gruppe, "Gruppe anlegen in $ou")) {
            New-ADGroup -Name $gruppe -GroupScope Global -GroupCategory Security -Path $ou
            Write-Host "Gruppe $gruppe angelegt." -ForegroundColor Yellow
        }
    }

    # 4. Benutzer anlegen und in die Gruppe aufnehmen
    if ($PSCmdlet.ShouldProcess($upn, "Benutzer anlegen in $ou")) {
        $passwort = New-Startpasswort
        try {
            New-ADUser -Name $anzeige `
                       -GivenName $vorname `
                       -Surname $nachname `
                       -DisplayName $anzeige `
                       -SamAccountName $sam `
                       -UserPrincipalName $upn `
                       -Department $abteilung `
                       -Path $ou `
                       -AccountPassword (ConvertTo-SecureString $passwort -AsPlainText -Force) `
                       -ChangePasswordAtLogon $true `
                       -Enabled $true `
                       -ErrorAction Stop

            Add-ADGroupMember -Identity $gruppe -Members $sam -ErrorAction Stop

            Write-Host "Angelegt: $anzeige -> $upn ($gruppe)" -ForegroundColor Green
            $eintrag.Startpasswort = $passwort
            $eintrag.Status        = 'Angelegt'
        }
        catch {
            Write-Warning "Fehler bei ${anzeige}: $($_.Exception.Message)"
            $eintrag.Status = "Fehler: $($_.Exception.Message)"
        }
    }
    else {
        $eintrag.Status = 'Testlauf (WhatIf)'
    }

    $eintrag
}

# --- Ergebnis ----------------------------------------------------------------

$ergebnis | Export-Csv -Path $ErgebnisPfad -Delimiter ';' -Encoding UTF8 -NoTypeInformation
$ergebnis | Format-Table Name, Abteilung, Benutzername, Status -AutoSize

if ($WhatIfPreference) {
    Write-Host "Testlauf beendet - es wurde nichts geändert." -ForegroundColor Cyan
}
else {
    Write-Host "Ergebnisliste mit Startpasswörtern gespeichert: $ErgebnisPfad" -ForegroundColor Cyan
    Write-Host "Hinweis: Passwörter sicher an die Mitarbeiter übergeben und die Datei danach löschen." -ForegroundColor Cyan
}
