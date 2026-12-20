# Path glob helper sourced by changeset.sh and change-kind.sh. See changeset.sh for the glob syntax.
# gfilter <match|nomatch> <newline-separated globs> filters paths from stdin by whether they match any glob.
gfilter() {
  GF_PATS="$2" awk -v mode="$1" '
  function conv(p,   i, c, n, r, depth, j) {
    if (substr(p, length(p)) == "/") p = substr(p, 1, length(p) - 1)
    r = ""; depth = 0; n = length(p); i = 1
    while (i <= n) {
      c = substr(p, i, 1)
      if (c == "*") {
        if (substr(p, i + 1, 1) == "*") {
          i++
          if (substr(p, i + 1, 1) == "/") { r = r "(.*/)?"; i++ } else r = r ".*"
        } else r = r "[^/]*"
      } else if (c == "?") r = r "[^/]"
      else if (c == "[") {
        j = index(substr(p, i), "]")
        if (j == 0) r = r "\\["
        else {
          c = substr(p, i, j)
          if (substr(c, 2, 1) == "!") c = "[^" substr(c, 3)
          r = r c; i += j - 1
        }
      }
      else if (c == "{") { r = r "("; depth++ }
      else if (c == "}" && depth > 0) { r = r ")"; depth-- }
      else if (c == "," && depth > 0) r = r "|"
      else if (index(".+()^$|\\{}", c) > 0) r = r "\\" c
      else r = r c
      i++
    }
    return "^(" r ")(/.*)?$"
  }
  BEGIN {
    np = split(ENVIRON["GF_PATS"], raw, "\n")
    for (k = 1; k <= np; k++) if (raw[k] != "") { m++; re[m] = conv(raw[k]) }
  }
  {
    hit = 0
    for (k = 1; k <= m; k++) if ($0 ~ re[k]) { hit = 1; break }
    if ((mode == "match" && hit) || (mode == "nomatch" && !hit)) print
  }'
}
