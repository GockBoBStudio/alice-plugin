# Print the detail sections for a row from a plan on stdin.
plan_detail() {
  awk -v id="$1" '
  /^#+ / {
    lv = index($0, " ") - 1
    if (cur && lv <= cur) cur = 0
    if (!cur && lv >= 3) {
      h = substr($0, lv + 2); c = substr(h, length(id) + 1, 1)
      if (index(h, id) == 1 && (c == "" || c == " " || c == "." || c == ":")) cur = lv
    }
  }
  cur { print }'
}
