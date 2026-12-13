#!/usr/bin/env python3
import sys
import ddddocr

def main():
    if len(sys.argv) < 2:
        sys.exit("Usage: python solve_captcha.py path/to/image.png")

    ocr = ddddocr.DdddOcr(show_ad=False)

    with open(sys.argv[1], 'rb') as f:
        image_bytes = f.read()

    res = ocr.classification(image_bytes)
    print(f"{res.upper()}")

if __name__ == "__main__":
    main()
