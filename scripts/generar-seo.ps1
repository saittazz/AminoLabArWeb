# =========================================================
#  AminoLabAr · generador de metadatos SEO/GEO
#  Lee sample-productos.csv (las mismas reglas que app.js) y regenera:
#    - el bloque JSON-LD de index.html (entre los marcadores SEO)
#    - llms.txt
#    - el <lastmod> de sitemap.xml (solo si algo cambió)
#  Uso: powershell -NoProfile -ExecutionPolicy Bypass -File scripts\generar-seo.ps1
# =========================================================
$ErrorActionPreference = "Stop"

$SITIO    = "https://aminolabarweb.vercel.app/"
$MARCA    = "AminoLabAr"
$EMAIL    = "info@aminolabar.com"
$TELEFONO = "+54 9 221 522-7060"   # el mismo número de WhatsApp de app.js (CONFIG.WHATSAPP)
$WHATSAPP = "https://wa.me/5492215227060"

$raiz     = Split-Path -Parent $PSScriptRoot
$rutaCsv  = Join-Path $raiz "sample-productos.csv"
$rutaHtml = Join-Path $raiz "index.html"
$rutaLlms = Join-Path $raiz "llms.txt"
$rutaMap  = Join-Path $raiz "sitemap.xml"
$utf8     = New-Object System.Text.UTF8Encoding($false)

$INICIO = "<!-- SEO: inicio JSON-LD (lo genera scripts/generar-seo.ps1, no editar a mano) -->"
$FIN    = "<!-- SEO: fin JSON-LD -->"

# --- Ayudas: mismas reglas que normalizar(), slug(), parseNumero() y urlImagen() de app.js ---
function Normalizar([string]$t) {
  $d = ([string]$t).Normalize([Text.NormalizationForm]::FormD)
  $sb = New-Object Text.StringBuilder
  foreach ($c in $d.ToCharArray()) {
    if ([Globalization.CharUnicodeInfo]::GetUnicodeCategory($c) -ne [Globalization.UnicodeCategory]::NonSpacingMark) { [void]$sb.Append($c) }
  }
  return $sb.ToString().Trim().ToLowerInvariant()
}
function Slug([string]$t) {
  $s = ((Normalizar $t) -replace '[^a-z0-9]+', '-').Trim('-')
  if ($s) { $s } else { "item" }
}
function Numero([string]$v) {
  $s = ([string]$v) -replace '[^\d,.-]', ''
  if ($s -notmatch '\d') { return [double]::NaN }
  $coma = $s.LastIndexOf(','); $punto = $s.LastIndexOf('.')
  if ($coma -gt -1 -and $punto -gt -1) {
    if ($coma -gt $punto) { $s = $s.Replace('.', '').Replace(',', '.') } else { $s = $s.Replace(',', '') }
  } elseif ($coma -gt -1) {
    $s = $s.Replace(',', '.')
  }
  $n = 0.0
  if ([double]::TryParse($s, [Globalization.NumberStyles]::Float, [Globalization.CultureInfo]::InvariantCulture, [ref]$n)) { $n } else { [double]::NaN }
}
function UrlImagen([string]$u) {
  if ($u -notmatch '^https?://') { return "" }
  $m = [regex]::Match($u, 'drive\.google\.com/(?:file/d/|open\?id=|uc\?(?:[^#]*&)?id=)([\w-]{10,})')
  if ($m.Success) { "https://drive.google.com/thumbnail?id=$($m.Groups[1].Value)&sz=w800" } else { $u }
}
function Precio([double]$n) { $n.ToString("0.00", [Globalization.CultureInfo]::InvariantCulture) }
function PrecioCorto([double]$n) { $n.ToString("0.##", [Globalization.CultureInfo]::InvariantCulture) }

# --- Leer el catálogo ---
$filas = (Get-Content -LiteralPath $rutaCsv -Raw -Encoding UTF8) | ConvertFrom-Csv
$registros = @()
$pos = 0
foreach ($f in $filas) {
  $pos++
  if ((Normalizar $f.activo) -ne "si") { continue }
  $precio = Numero $f.precio_usd
  if (-not $f.producto.Trim() -or -not ($precio -gt 0)) { continue }
  $stock = Numero $f.stock
  if ([double]::IsNaN($stock)) { $stock = 0 }
  $orden = Numero $f.orden
  if ([double]::IsNaN($orden)) { $orden = [double]::PositiveInfinity }
  $grupo = $f.grupo.Trim(); if (-not $grupo) { $grupo = "Otros productos" }
  $registros += [pscustomobject]@{
    pos = $pos; orden = $orden; grupo = $grupo; producto = $f.producto.Trim()
    descripcion = $f.descripcion.Trim(); imagen = UrlImagen $f.imagen_url.Trim()
    variante = $f.variante.Trim(); precio = $precio; stock = [math]::Max(0, [math]::Floor($stock))
  }
}
$registros = $registros | Sort-Object orden, pos

$grupos = New-Object Collections.Specialized.OrderedDictionary
$idsUsados = @{}
foreach ($r in $registros) {
  $kg = Normalizar $r.grupo
  if (-not $grupos.Contains($kg)) {
    $base = "grupo-$(Slug $r.grupo)"; $id = $base; $n = 2
    while ($idsUsados.ContainsKey($id)) { $id = "$base-$n"; $n++ }
    $idsUsados[$id] = $true
    $grupos[$kg] = [pscustomobject]@{ id = $id; nombre = $r.grupo; productos = (New-Object Collections.Specialized.OrderedDictionary) }
  }
  $g = $grupos[$kg]
  $kp = Normalizar $r.producto
  if (-not $g.productos.Contains($kp)) {
    $g.productos[$kp] = [pscustomobject]@{ nombre = $r.producto; descripcion = $r.descripcion; imagen = $r.imagen; variantes = New-Object Collections.ArrayList }
  }
  $p = $g.productos[$kp]
  if (-not $p.descripcion) { $p.descripcion = $r.descripcion }
  if (-not $p.imagen) { $p.imagen = $r.imagen }
  [void]$p.variantes.Add($r)
}

# --- JSON-LD ---
$orgId = "${SITIO}#organization"
$elementos = @()
$posicion = 0
foreach ($g in $grupos.Values) {
  foreach ($p in $g.productos.Values) {
    $posicion++
    $ofertas = @()
    foreach ($v in $p.variantes) {
      $oferta = [ordered]@{ "@type" = "Offer" }
      if ($v.variante) { $oferta.name = $v.variante }
      $oferta.price = Precio $v.precio
      $oferta.priceCurrency = "USD"
      $oferta.availability = if ($v.stock -gt 0) { "https://schema.org/InStock" } else { "https://schema.org/OutOfStock" }
      $oferta.itemCondition = "https://schema.org/NewCondition"
      $oferta.url = "$SITIO#$($g.id)"
      $oferta.seller = @{ "@id" = $orgId }
      $ofertas += $oferta
    }
    $producto = [ordered]@{ "@type" = "Product"; name = $p.nombre }
    if ($p.descripcion) { $producto.description = $p.descripcion }
    if ($p.imagen) { $producto.image = $p.imagen }
    $producto.category = $g.nombre
    $producto.url = "$SITIO#$($g.id)"
    $producto.offers = $ofertas
    $elementos += [ordered]@{ "@type" = "ListItem"; position = $posicion; item = $producto }
  }
}

$grafo = [ordered]@{
  "@context" = "https://schema.org"
  "@graph" = @(
    [ordered]@{
      "@type" = "OnlineStore"
      "@id" = $orgId
      name = $MARCA
      url = $SITIO
      logo = "${SITIO}logo.jpg"
      image = "${SITIO}og-imagen.jpg"
      description = "Tienda online argentina de péptidos de investigación. Comparte los certificados de análisis (COA) de sus productos y atiende los pedidos por WhatsApp."
      email = $EMAIL
      telephone = $TELEFONO
      contactPoint = @([ordered]@{
        "@type" = "ContactPoint"
        contactType = "customer service"
        telephone = $TELEFONO
        email = $EMAIL
        url = $WHATSAPP
        areaServed = "AR"
        availableLanguage = "es"
      })
      areaServed = [ordered]@{ "@type" = "Country"; name = "Argentina" }
    },
    [ordered]@{
      "@type" = "WebSite"
      "@id" = "${SITIO}#website"
      name = $MARCA
      url = $SITIO
      inLanguage = "es-AR"
      publisher = @{ "@id" = $orgId }
    },
    [ordered]@{
      "@type" = "CollectionPage"
      "@id" = "${SITIO}#catalogo"
      name = "$MARCA · Catálogo"
      url = $SITIO
      inLanguage = "es-AR"
      isPartOf = @{ "@id" = "${SITIO}#website" }
      about = @{ "@id" = $orgId }
      mainEntity = [ordered]@{
        "@type" = "ItemList"
        name = "Catálogo de $MARCA"
        numberOfItems = $posicion
        itemListElement = $elementos
      }
    }
  )
}

# ConvertTo-Json de PowerShell 5.1 escapa <, >, & y ' como \u00xx: el bloque no puede cerrar el <script>.
$json = $grafo | ConvertTo-Json -Depth 20 -Compress
$bloque = "$INICIO`n  <script type=`"application/ld+json`">$json</script>`n  $FIN"

# --- index.html ---
$html = [IO.File]::ReadAllText($rutaHtml, $utf8)
$i = $html.IndexOf($INICIO); $j = $html.IndexOf($FIN)
if ($i -lt 0 -or $j -lt $i) { throw "No encontré los marcadores SEO en index.html." }
$htmlNuevo = $html.Substring(0, $i) + $bloque + $html.Substring($j + $FIN.Length)

# --- llms.txt ---
$lineas = New-Object Collections.ArrayList
[void]$lineas.Add("# $MARCA")
[void]$lineas.Add("")
[void]$lineas.Add("> $MARCA es una tienda online argentina de péptidos de investigación. Comparte los certificados de análisis (COA) de sus productos. Los pedidos se arman en el catálogo web y se envían por WhatsApp. Productos para uso exclusivo en investigación de laboratorio, no para consumo humano.")
[void]$lineas.Add("")
[void]$lineas.Add("- Catálogo: $SITIO")
[void]$lineas.Add("- Precios: en dólares (USD); en pesos se calculan con el dólar blue (venta) del día.")
[void]$lineas.Add("- Medios de pago: transferencia bancaria o cripto (USDT, con descuento).")
[void]$lineas.Add("- Contacto: WhatsApp $TELEFONO ($WHATSAPP) · $EMAIL")
[void]$lineas.Add("")
[void]$lineas.Add("## Catálogo")
foreach ($g in $grupos.Values) {
  [void]$lineas.Add("")
  [void]$lineas.Add("### $($g.nombre)")
  foreach ($p in $g.productos.Values) {
    $pres = ($p.variantes | ForEach-Object {
      $t = if ($_.variante) { "$($_.variante): USD $(PrecioCorto $_.precio)" } else { "USD $(PrecioCorto $_.precio)" }
      if ($_.stock -le 0) { "$t (sin stock)" } else { $t }
    }) -join "; "
    [void]$lineas.Add("- [$($p.nombre)]($SITIO#$($g.id)): $pres")
  }
}
$llmsNuevo = ($lineas -join "`n") + "`n"
$llmsViejo = if (Test-Path $rutaLlms) { [IO.File]::ReadAllText($rutaLlms, $utf8) } else { "" }

# --- Escribir y actualizar el lastmod solo si cambió algo ---
$cambio = ($htmlNuevo -ne $html) -or ($llmsNuevo -ne $llmsViejo)
if ($htmlNuevo -ne $html) { [IO.File]::WriteAllText($rutaHtml, $htmlNuevo, $utf8) }
if ($llmsNuevo -ne $llmsViejo) { [IO.File]::WriteAllText($rutaLlms, $llmsNuevo, $utf8) }
if ($cambio) {
  $hoy = [TimeZoneInfo]::ConvertTimeBySystemTimeZoneId([DateTime]::UtcNow, "Argentina Standard Time").ToString("yyyy-MM-dd")
  $mapa = [IO.File]::ReadAllText($rutaMap, $utf8)
  $mapa = [regex]::Replace($mapa, '<lastmod>[^<]*</lastmod>', "<lastmod>$hoy</lastmod>")
  [IO.File]::WriteAllText($rutaMap, $mapa, $utf8)
  Write-Host "SEO actualizado: $posicion productos en el JSON-LD y en llms.txt (lastmod $hoy)."
} else {
  Write-Host "SEO sin cambios."
}
