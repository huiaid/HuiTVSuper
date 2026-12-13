# usage: double_ask IMAGE -> echoes agreed code, or empty (returns 1) on mismatch/error
double_ask(){
  local img="$1" ep="${EP:-http://192.168.1.76:5000/human-messenger}" t; t=$(mktemp -d)
  curl -sS -m 150 -X POST "$ep" -F "image=@$img" > "$t/a" 2>&1 &
  local p1=$!
  curl -sS -m 150 -X POST "$ep" -F "image=@$img" > "$t/b" 2>&1 &
  local p2=$!
  wait $p1; wait $p2
  local a b; a=$(python3 -c 'import sys,json;print(json.load(open(sys.argv[1])).get("text","").strip())' "$t/a" 2>/dev/null)
  b=$(python3 -c 'import sys,json;print(json.load(open(sys.argv[1])).get("text","").strip())' "$t/b" 2>/dev/null)
  echo "  answer1=[$a] answer2=[$b] raw1=$(head -c 120 "$t/a") raw2=$(head -c 120 "$t/b")" >&2
  rm -rf "$t"
  if [ -n "$a" ] && [ "$a" = "$b" ]; then echo "$a"; return 0; fi
  echo "  MISMATCH or missing answer: NOT submitting" >&2; return 1
}
