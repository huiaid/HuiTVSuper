# usage: sequential_ask IMAGE -> echoes agreed code, or empty (returns 1) on mismatch/error
# Posts ONE image, waits for answer, then posts the SAME image again. Submit only if texts agree.
# Do NOT use parallel double_ask (posts both at once).
sequential_ask(){
  local img="$1" ep="${EP:-http://192.168.1.76:5000/human-messenger}" t a b
  t=$(mktemp -d)
  echo "  [seq-ask] POST #1 ..." >&2
  curl -sS -m 150 -X POST "$ep" -F "image=@$img" > "$t/a" 2>&1
  a=$(python3 -c 'import sys,json;print(json.load(open(sys.argv[1])).get("text","").strip())' "$t/a" 2>/dev/null)
  echo "  [seq-ask] answer1=[$a] raw1=$(head -c 160 "$t/a")" >&2
  if [ -z "$a" ]; then
    echo "  [seq-ask] empty answer1; NOT posting #2" >&2
    rm -rf "$t"; return 1
  fi
  echo "  [seq-ask] POST #2 (same image) ..." >&2
  curl -sS -m 150 -X POST "$ep" -F "image=@$img" > "$t/b" 2>&1
  b=$(python3 -c 'import sys,json;print(json.load(open(sys.argv[1])).get("text","").strip())' "$t/b" 2>/dev/null)
  echo "  [seq-ask] answer2=[$b] raw2=$(head -c 160 "$t/b")" >&2
  rm -rf "$t"
  if [ -n "$a" ] && [ "$a" = "$b" ]; then echo "$a"; return 0; fi
  echo "  MISMATCH or missing answer: NOT submitting" >&2; return 1
}
