import SwiftUI
import WebKit
import UniformTypeIdentifiers
import Vision
import PDFKit
import UIKit

struct ContentView: View {
    var body: some View {
        WebAppView().ignoresSafeArea()
    }
}

struct WebAppView: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> WebViewController { WebViewController() }
    func updateUIViewController(_ vc: WebViewController, context: Context) {}
}

struct OCRResult {
    var fullText: String
    var company:  String
    var amount:   String
    var date:     String
}

class OCREngine {
    static let knownInsurers = [
        "CSS","AXA","Zurich","La Mobiliare","Mobiliare","Helsana","Swica",
        "Sanitas","KPT","Concordia","Visana","ÖKK","Sympany","Atupri",
        "Assura","Supra","Groupe Mutuel","EGK","Generali","Allianz",
        "Helvetia","Vaudoise","Baloise","TCS","CAP","DAS","Smile"
    ]

    static func extractText(from image: UIImage, completion: @escaping (OCRResult) -> Void) {
        guard let cgImage = image.cgImage else {
            completion(OCRResult(fullText:"",company:"",amount:"",date:"")); return
        }
        let request = VNRecognizeTextRequest { req, _ in
            let texts = (req.results as? [VNRecognizedTextObservation] ?? [])
                .compactMap { $0.topCandidates(1).first?.string }
            let full = texts.joined(separator: "\n")
            completion(parseOCR(full))
        }
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["it","de","fr","en"]
        request.usesLanguageCorrection = true
        DispatchQueue.global(qos: .userInitiated).async {
            try? VNImageRequestHandler(cgImage: cgImage, options: [:]).perform([request])
        }
    }

    static func extractText(from pdfURL: URL, completion: @escaping (OCRResult) -> Void) {
        guard let doc = PDFDocument(url: pdfURL) else {
            completion(OCRResult(fullText:"",company:"",amount:"",date:"")); return
        }
        DispatchQueue.global(qos: .userInitiated).async {
            var fullText = ""
            for i in 0..<min(doc.pageCount, 3) {
                fullText += doc.page(at: i)?.string ?? ""
            }
            if fullText.count > 50 {
                DispatchQueue.main.async { completion(parseOCR(fullText)) }
                return
            }
            guard let page = doc.page(at: 0) else {
                DispatchQueue.main.async { completion(OCRResult(fullText:"",company:"",amount:"",date:"")) }
                return
            }
            let bounds = page.bounds(for: .mediaBox)
            let scale: CGFloat = 2.0
            let size = CGSize(width: bounds.width*scale, height: bounds.height*scale)
            UIGraphicsBeginImageContextWithOptions(size, true, 1.0)
            if let ctx = UIGraphicsGetCurrentContext() {
                ctx.setFillColor(UIColor.white.cgColor)
                ctx.fill(CGRect(origin:.zero, size:size))
                ctx.scaleBy(x: scale, y: scale)
                page.draw(with: .mediaBox, to: ctx)
            }
            let img = UIGraphicsGetImageFromCurrentImageContext()
            UIGraphicsEndImageContext()
            if let img = img {
                extractText(from: img, completion: completion)
            } else {
                DispatchQueue.main.async { completion(OCRResult(fullText:"",company:"",amount:"",date:"")) }
            }
        }
    }

    static func parseOCR(_ text: String) -> OCRResult {
        var company = ""
        for ins in knownInsurers {
            if text.range(of: ins, options: .caseInsensitive) != nil { company = ins; break }
        }

        var amount = ""
        let amtPatterns = [
            "CHF\\s*([\\d\']{1,10}[.,]\\d{2})",
            "Fr\\.?\\s*([\\d\']{1,10}[.,]\\d{2})",
            "([\\d\']{1,10}[.,]\\d{2})\\s*CHF",
            "Total[e]?[^\\d]*([\\d\']{1,8}[.,]\\d{2})",
            "Betrag[^\\d]*([\\d\']{1,8}[.,]\\d{2})",
            "Montant[^\\d]*([\\d\']{1,8}[.,]\\d{2})"
        ]
        for p in amtPatterns {
            if let rx = try? NSRegularExpression(pattern: p, options: .caseInsensitive) {
                let r = NSRange(text.startIndex..., in: text)
                if let m = rx.firstMatch(in: text, range: r), let gr = Range(m.range(at:1), in: text) {
                    amount = String(text[gr]).replacingOccurrences(of:"'",with:"").replacingOccurrences(of:",",with:".")
                    break
                }
            }
        }

        var date = ""
        let datePats: [(String,String)] = [
            ("(\\d{2})\\.(\\d{2})\\.(\\d{4})", "dot"),
            ("(\\d{2})/(\\d{2})/(\\d{4})", "slash"),
            ("(\\d{4})-(\\d{2})-(\\d{2})", "iso")
        ]
        for (p, fmt) in datePats {
            if let rx = try? NSRegularExpression(pattern: p) {
                let r = NSRange(text.startIndex..., in: text)
                if let m = rx.firstMatch(in: text, range: r), let gr = Range(m.range(at: 0), in: text) {
                    let raw = String(text[gr])
                    if fmt == "dot" {
                        let parts = raw.split(separator: ".")
                        if parts.count == 3 { date = "\(parts[2])-\(parts[1])-\(parts[0])" }
                    } else if fmt == "slash" {
                        let parts = raw.split(separator: "/")
                        if parts.count == 3 { date = "\(parts[2])-\(parts[1])-\(parts[0])" }
                    } else { date = raw }
                    break
                }
            }
        }
        return OCRResult(fullText: text, company: company, amount: amount, date: date)
    }
}

class WebViewController: UIViewController, WKNavigationDelegate, WKUIDelegate,
                          UIDocumentPickerDelegate, UIImagePickerControllerDelegate,
                          UINavigationControllerDelegate {

    var webView: WKWebView!
    var fileCompletion: (([URL]?) -> Void)?

    let html = """
    <!DOCTYPE html>
    <html lang="it">
    <head>
    <meta charset="UTF-8">
    <meta name="viewport" content="width=device-width, initial-scale=1.0, viewport-fit=cover, user-scalable=no">
    <meta name="apple-mobile-web-app-capable" content="yes">
    <meta name="apple-mobile-web-app-status-bar-style" content="black-translucent">
    <meta name="apple-mobile-web-app-title" content="PolizzeApp">
    <meta name="theme-color" content="#F5F4F0">
    <title>PolizzeApp</title>
    <style>
    @import url('https://fonts.googleapis.com/css2?family=DM+Sans:ital,opsz,wght@0,9..40,300;0,9..40,400;0,9..40,500;0,9..40,600;1,9..40,400&family=DM+Mono:wght@400;500&display=swap');
    
    :root {
      --bg: #F5F4F0;
      --surface: #FFFFFF;
      --border: rgba(0,0,0,0.07);
      --border-med: rgba(0,0,0,0.12);
      --text: #1A1A18;
      --text-2: #6B6B64;
      --text-3: #ADADAA;
      --blue: #1C5FD1;
      --blue-bg: #EBF1FC;
      --blue-text: #1C4FA0;
      --green: #1A7A4A;
      --green-bg: #E8F5EE;
      --green-text: #135C38;
      --amber: #A05C10;
      --amber-bg: #FBF0E0;
      --amber-text: #7A4510;
      --red: #C0392B;
      --red-bg: #FDECEB;
      --purple-bg: #EEEDFE;
      --purple-text: #3C3489;
      --font: 'DM Sans', sans-serif;
      --mono: 'DM Mono', monospace;
      --r: 14px;
      --r-sm: 10px;
      --safe-top: env(safe-area-inset-top, 0px);
      --safe-bottom: env(safe-area-inset-bottom, 0px);
    }
    
    * { box-sizing: border-box; margin: 0; padding: 0; -webkit-tap-highlight-color: transparent; }
    
    html, body {
      height: 100%;
      overflow: hidden;
      font-family: var(--font);
      background: var(--bg);
      color: var(--text);
      -webkit-font-smoothing: antialiased;
    }
    
    /* ── APP SHELL ── */
    #app {
      height: 100vh;
      height: 100dvh;
      display: flex;
      flex-direction: column;
      overflow: hidden;
      position: relative;
    }
    
    /* ── SCREENS ── */
    .screen {
      display: none;
      flex-direction: column;
      flex: 1;
      overflow: hidden;
      background: var(--bg);
      animation: fadeIn .18s ease;
    }
    .screen.active { display: flex; }
    @keyframes fadeIn { from { opacity: 0; transform: translateY(4px); } to { opacity: 1; transform: none; } }

    /* ── OCR SPINNER OVERLAY ── */
    .ocr-overlay {
      position: fixed; inset: 0; z-index: 999;
      background: rgba(0,0,0,0.45);
      display: none; align-items: center; justify-content: center;
    }
    .ocr-overlay.show { display: flex; }
    .ocr-box {
      background: #fff; border-radius: 16px; padding: 26px 30px;
      display: flex; flex-direction: column; align-items: center; gap: 14px;
      box-shadow: 0 12px 40px rgba(0,0,0,0.2);
    }
    .ocr-spin {
      width: 34px; height: 34px; border-radius: 50%;
      border: 3px solid var(--border); border-top-color: var(--blue);
      animation: ocrSpin .8s linear infinite;
    }
    .ocr-text { font-size: 14px; font-weight: 600; color: var(--text); }
    @keyframes ocrSpin { to { transform: rotate(360deg); } }

    /* ── STATUS BAR SPACER ── */
    .status-spacer {
      height: calc(var(--safe-top) + 14px);
      min-height: 50px;
      background: var(--surface);
      flex-shrink: 0;
    }
    
    /* ── NAV BAR ── */
    .nav-bar {
      background: var(--surface);
      padding: 12px 16px 10px;
      display: flex;
      align-items: center;
      border-bottom: 1px solid var(--border);
      flex-shrink: 0;
    }
    .nav-back {
      font-size: 15px;
      color: var(--blue);
      cursor: pointer;
      display: flex;
      align-items: center;
      gap: 4px;
      font-weight: 500;
      min-width: 60px;
    }
    .nav-back svg { width: 18px; height: 18px; }
    .nav-title { font-size: 16px; font-weight: 600; color: var(--text); flex: 1; text-align: center; }
    .nav-action { font-size: 15px; color: var(--blue); font-weight: 500; cursor: pointer; min-width: 60px; text-align: right; }
    
    /* ── SCROLLABLE CONTENT ── */
    .content {
      flex: 1;
      overflow-y: auto;
      -webkit-overflow-scrolling: touch;
      padding: 16px;
      overscroll-behavior: contain;
    }
    
    /* ── TAB BAR ── */
    .tab-bar {
      display: flex;
      border-top: 1px solid var(--border);
      background: var(--surface);
      padding: 8px 0;
      padding-bottom: calc(8px + var(--safe-bottom));
      flex-shrink: 0;
    }
    .tab-item {
      flex: 1;
      display: flex;
      flex-direction: column;
      align-items: center;
      gap: 3px;
      cursor: pointer;
      font-size: 10px;
      color: var(--text-3);
      font-weight: 500;
      padding: 4px 0;
      transition: color .12s;
      position: relative;
    }
    .tab-item.active { color: var(--blue); }
    .tab-item svg { width: 24px; height: 24px; }
    .tab-badge {
      position: absolute;
      top: 0; right: calc(50% - 22px);
      width: 8px; height: 8px;
      border-radius: 50%;
      background: var(--red);
      border: 1.5px solid var(--surface);
    }
    
    /* ── EMPTY STATE ── */
    .empty-state {
      flex: 1;
      display: flex;
      flex-direction: column;
      align-items: center;
      justify-content: center;
      padding: 40px 32px;
      text-align: center;
    }
    .empty-icon {
      width: 72px; height: 72px;
      border-radius: 20px;
      background: var(--border);
      display: flex;
      align-items: center;
      justify-content: center;
      margin-bottom: 18px;
    }
    .empty-icon svg { width: 34px; height: 34px; color: var(--text-3); }
    .empty-title { font-size: 17px; font-weight: 600; margin-bottom: 8px; }
    .empty-sub { font-size: 14px; color: var(--text-2); line-height: 1.6; margin-bottom: 24px; }
    
    /* ── CARDS ── */
    .section-label {
      font-size: 11px; font-weight: 600; color: var(--text-3);
      letter-spacing: .07em; text-transform: uppercase; margin-bottom: 8px;
    }
    .card-group { border-radius: var(--r); overflow: hidden; margin-bottom: 16px; box-shadow: 0 1px 3px rgba(0,0,0,0.05); }
    .card-row {
      background: var(--surface);
      display: flex;
      align-items: center;
      gap: 12px;
      padding: 13px 16px;
      border-bottom: 1px solid var(--border);
      cursor: pointer;
      transition: background .1s;
      -webkit-tap-highlight-color: rgba(0,0,0,0.05);
    }
    .card-row:last-child { border-bottom: none; }
    .card-row:active { background: #f0efe9; }
    
    .row-icon {
      width: 38px; height: 38px; border-radius: 10px;
      display: flex; align-items: center; justify-content: center; flex-shrink: 0;
    }
    .row-icon svg { width: 20px; height: 20px; }
    .ic-health { background: var(--green-bg); color: var(--green); }
    .ic-rc { background: var(--blue-bg); color: var(--blue); }
    .ic-pillar { background: var(--amber-bg); color: var(--amber); }
    .ic-home { background: var(--purple-bg); color: var(--purple-text); }
    .ic-red { background: var(--red-bg); color: var(--red); }
    .ic-grey { background: var(--border); color: var(--text-2); }
    .ic-rent { background: #EDE9F7; color: #3C3489; }
    .ic-leasing { background: #E1F5EE; color: #0F6E56; }
    .ic-phone { background: #FAEAE4; color: #993C1D; }
    .ic-transport { background: #EAF3DE; color: #3B6D11; }
    .ic-serafe { background: #EDEBE3; color: #5F5E5A; }
    .ic-tax { background: #FBEAF0; color: #993556; }
    
    .row-main { flex: 1; min-width: 0; }
    .row-title { font-size: 15px; font-weight: 500; color: var(--text); white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
    .row-sub { font-size: 12px; color: var(--text-2); margin-top: 1px; }
    .row-right { text-align: right; flex-shrink: 0; }
    .row-price { font-size: 15px; font-weight: 600; color: var(--text); }
    .badge { font-size: 10px; font-weight: 500; padding: 3px 8px; border-radius: 20px; display: inline-block; margin-top: 2px; }
    .b-green { background: var(--green-bg); color: var(--green-text); }
    .b-amber { background: var(--amber-bg); color: var(--amber-text); }
    .b-red { background: var(--red-bg); color: var(--red); }
    .row-chevron { color: var(--text-3); margin-left: 4px; }
    .row-chevron svg { width: 14px; height: 14px; }
    
    /* ── SUMMARY CARD ── */
    .summary-card {
      background: var(--blue);
      border-radius: var(--r);
      padding: 18px;
      margin-bottom: 20px;
      color: #fff;
      display: flex;
      justify-content: space-between;
      align-items: center;
    }
    .sum-left {}
    .sum-num { font-size: 28px; font-weight: 600; letter-spacing: -0.6px; }
    .sum-label { font-size: 12px; opacity: .75; margin-top: 2px; }
    .sum-btn {
      background: rgba(255,255,255,.18);
      font-size: 12px; font-weight: 500;
      padding: 8px 14px; border-radius: 20px;
      display: flex; align-items: center; gap: 5px;
      cursor: pointer; transition: background .1s;
    }
    .sum-btn:active { background: rgba(255,255,255,.28); }
    .sum-btn svg { width: 14px; height: 14px; }
    
    /* ── ADD BUTTON ── */
    .add-fab {
      position: fixed; bottom: calc(72px + var(--safe-bottom)); right: 20px;
      width: 54px; height: 54px;
      border-radius: 50%;
      background: var(--blue);
      color: #fff;
      display: flex; align-items: center; justify-content: center;
      box-shadow: 0 4px 16px rgba(28,95,209,.35);
      cursor: pointer;
      border: none;
      transition: transform .12s, box-shadow .12s;
      z-index: 100;
    }
    .add-fab:active { transform: scale(.94); box-shadow: 0 2px 8px rgba(28,95,209,.3); }
    .add-fab svg { width: 26px; height: 26px; }
    
    /* ── BUTTONS ── */
    .btn-primary {
      width: 100%; padding: 15px;
      background: var(--text); color: #fff;
      border: none; border-radius: var(--r-sm);
      font-size: 15px; font-weight: 500;
      cursor: pointer; font-family: var(--font);
      transition: opacity .12s; margin-top: 8px;
    }
    .btn-primary:active { opacity: .85; }
    .btn-blue {
      width: 100%; padding: 15px;
      background: var(--blue); color: #fff;
      border: none; border-radius: var(--r-sm);
      font-size: 15px; font-weight: 500;
      cursor: pointer; font-family: var(--font);
      transition: opacity .12s;
    }
    .btn-blue:active { opacity: .88; }
    .btn-ghost {
      width: 100%; padding: 13px;
      background: none; border: 1px solid var(--border-med);
      border-radius: var(--r-sm);
      font-size: 14px; color: var(--text-2);
      cursor: pointer; font-family: var(--font);
      margin-top: 10px;
    }
    .btn-add {
      width: 100%; padding: 13px;
      background: none;
      border: 1.5px dashed var(--border-med);
      border-radius: var(--r-sm);
      font-size: 14px; color: var(--text-2);
      cursor: pointer; font-family: var(--font);
      display: flex; align-items: center; justify-content: center; gap: 8px;
      margin-top: 8px;
    }
    .btn-add svg { width: 16px; height: 16px; }
    
    /* ── INFO ROWS ── */
    .info-group { background: var(--surface); border-radius: var(--r-sm); overflow: hidden; margin-bottom: 12px; box-shadow: 0 1px 3px rgba(0,0,0,0.04); }
    .info-row {
      display: flex; justify-content: space-between; align-items: center;
      padding: 13px 16px; border-bottom: 1px solid var(--border);
      font-size: 14px;
    }
    .info-row:last-child { border-bottom: none; }
    .info-label { color: var(--text-2); }
    .info-val { font-weight: 500; color: var(--text); }
    .info-val.warn { color: var(--amber); }
    .info-val.ok { color: var(--green); }
    
    /* ── UPLOAD AREA ── */
    .upload-area {
      border: 1.5px dashed var(--border-med);
      border-radius: var(--r);
      padding: 36px 20px;
      text-align: center;
      margin-bottom: 16px;
      cursor: pointer;
      position: relative;
    }
    .upload-area:active { background: rgba(0,0,0,0.03); }
    .upload-area input[type=file] {
      position: absolute; inset: 0;
      opacity: 0; cursor: pointer;
      width: 100%; height: 100%;
    }
    .upload-icon { margin-bottom: 10px; }
    .upload-icon svg { width: 44px; height: 44px; color: var(--text-3); }
    .upload-title { font-size: 15px; font-weight: 500; margin-bottom: 4px; }
    .upload-sub { font-size: 13px; color: var(--text-2); }
    
    /* ── DOC ITEMS ── */
    .doc-item {
      display: flex; align-items: center; gap: 12px;
      padding: 12px 16px;
      border-bottom: 1px solid var(--border);
      background: var(--surface);
    }
    .doc-item:last-child { border-bottom: none; }
    .doc-icon {
      width: 36px; height: 36px;
      background: var(--red-bg); color: var(--red);
      border-radius: 9px;
      display: flex; align-items: center; justify-content: center; flex-shrink: 0;
    }
    .doc-icon svg { width: 18px; height: 18px; }
    .doc-name { font-size: 13px; font-weight: 500; }
    .doc-date { font-size: 11px; color: var(--text-3); margin-top: 1px; }
    .doc-dl { margin-left: auto; color: var(--text-3); }
    .doc-dl svg { width: 18px; height: 18px; }
    
    /* ── STATS ── */
    .stat-hero {
      background: var(--surface); border-radius: var(--r);
      padding: 18px; margin-bottom: 14px;
      box-shadow: 0 1px 3px rgba(0,0,0,0.05);
    }
    .stat-num { font-size: 34px; font-weight: 600; letter-spacing: -1px; }
    .stat-label { font-size: 12px; color: var(--text-2); margin-top: 3px; }
    .stat-grid { display: grid; grid-template-columns: 1fr 1fr; gap: 10px; margin-bottom: 14px; }
    .stat-mini {
      background: var(--surface); border-radius: var(--r-sm);
      padding: 14px; box-shadow: 0 1px 3px rgba(0,0,0,0.04);
    }
    .stat-mini-num { font-size: 20px; font-weight: 600; }
    .stat-mini-label { font-size: 11px; color: var(--text-2); margin-top: 3px; }
    .bar-section { background: var(--surface); border-radius: var(--r-sm); padding: 16px; margin-bottom: 14px; box-shadow: 0 1px 3px rgba(0,0,0,0.04); }
    .bar-section-title { font-size: 13px; font-weight: 500; margin-bottom: 14px; }
    .bar-row { display: flex; align-items: center; gap: 10px; margin-bottom: 10px; font-size: 12px; }
    .bar-row:last-child { margin-bottom: 0; }
    .bar-label { width: 72px; color: var(--text-2); text-align: right; flex-shrink: 0; }
    .bar-track { flex: 1; height: 8px; background: var(--bg); border-radius: 4px; overflow: hidden; }
    .bar-fill { height: 100%; border-radius: 4px; transition: width .6s ease; }
    .bar-val { width: 52px; text-align: right; font-weight: 500; flex-shrink: 0; }
    
    /* ── INVOICE ── */
    .inv-item {
      background: var(--surface); border-radius: var(--r-sm);
      padding: 14px 16px; margin-bottom: 8px;
      display: flex; align-items: center; gap: 12px;
      box-shadow: 0 1px 3px rgba(0,0,0,0.04);
    }
    .inv-dot { width: 10px; height: 10px; border-radius: 50%; flex-shrink: 0; }
    .inv-dot.due { background: var(--amber); }
    .inv-dot.paid { background: var(--green); }
    .inv-name { font-size: 14px; font-weight: 500; }
    .inv-date { font-size: 11px; color: var(--text-2); margin-top: 1px; }
    .inv-amount { margin-left: auto; font-size: 15px; font-weight: 600; }
    
    /* ── ALERT BANNER ── */
    .alert-banner {
      background: var(--amber-bg); border-radius: var(--r-sm);
      padding: 12px 14px; margin-bottom: 14px;
      display: flex; align-items: flex-start; gap: 10px;
      font-size: 13px; color: var(--amber-text);
    }
    .alert-banner svg { width: 18px; height: 18px; flex-shrink: 0; margin-top: 1px; }
    
    /* ── SCADENZE ── */
    .scad-item {
      display: flex; align-items: center; gap: 14px;
      padding: 14px 16px; background: var(--surface);
      border-bottom: 1px solid var(--border);
    }
    .scad-item:last-child { border-bottom: none; }
    .scad-date { width: 44px; text-align: center; flex-shrink: 0; }
    .scad-month { font-size: 10px; text-transform: uppercase; letter-spacing: .06em; color: var(--text-2); }
    .scad-day { font-size: 22px; font-weight: 600; line-height: 1.1; }
    .scad-name { font-size: 14px; font-weight: 500; }
    .scad-desc { font-size: 12px; color: var(--text-2); margin-top: 2px; }
    .scad-dot { width: 8px; height: 8px; border-radius: 50%; margin-left: auto; flex-shrink: 0; }
    .scad-dot.alert { background: var(--red); }
    .scad-dot.neutral { background: var(--border-med); }
    
    /* ── PROFILO ── */
    .profile-header {
      background: var(--surface); padding: 24px 16px 18px;
      display: flex; flex-direction: column; align-items: center;
      border-bottom: 1px solid var(--border);
    }
    .avatar {
      width: 72px; height: 72px; border-radius: 50%;
      background: var(--blue); color: #fff;
      font-size: 26px; font-weight: 600;
      display: flex; align-items: center; justify-content: center;
      margin-bottom: 12px;
    }
    .profile-name-text { font-size: 19px; font-weight: 600; }
    .profile-email { font-size: 13px; color: var(--text-2); margin-top: 2px; }
    .plan-pill {
      display: inline-flex; align-items: center; gap: 5px;
      font-size: 11px; font-weight: 500;
      background: var(--amber-bg); color: var(--amber-text);
      padding: 4px 12px; border-radius: 20px; margin-top: 8px;
    }
    .plan-pill svg { width: 11px; height: 11px; }
    
    /* ── ONBOARDING ── */
    .ob-screen {
      flex: 1; display: flex; flex-direction: column;
      background: var(--bg); overflow: hidden;
    }
    .ob-hero {
      flex: 1; display: flex; flex-direction: column;
      align-items: center; justify-content: center;
      padding: 40px 28px 16px; text-align: center;
    }
    .ob-logo {
      width: 80px; height: 80px; border-radius: 24px;
      background: var(--blue); color: #fff;
      display: flex; align-items: center; justify-content: center;
      margin-bottom: 24px;
      box-shadow: 0 12px 32px rgba(28,95,209,.28);
    }
    .ob-logo svg { width: 40px; height: 40px; }
    .ob-title { font-size: 26px; font-weight: 600; letter-spacing: -0.5px; margin-bottom: 10px; }
    .ob-sub { font-size: 15px; color: var(--text-2); line-height: 1.65; }
    .ob-features { background: var(--surface); border-radius: var(--r); padding: 4px 16px; margin-top: 24px; width: 100%; }
    .ob-feat { display: flex; align-items: center; gap: 12px; padding: 12px 0; border-bottom: 1px solid var(--border); }
    .ob-feat:last-child { border-bottom: none; }
    .ob-feat-icon { width: 36px; height: 36px; border-radius: 10px; display: flex; align-items: center; justify-content: center; flex-shrink: 0; }
    .ob-feat-icon svg { width: 18px; height: 18px; }
    .ob-feat-title { font-size: 14px; font-weight: 500; }
    .ob-feat-desc { font-size: 12px; color: var(--text-2); margin-top: 1px; }
    .ob-footer {
      padding: 16px 24px;
      padding-bottom: calc(16px + var(--safe-bottom));
    }
    
    /* ── SUCCESS ── */
    .success-center {
      flex: 1; display: flex; flex-direction: column;
      align-items: center; justify-content: center;
      padding: 40px 32px; text-align: center;
    }
    .success-circle {
      width: 72px; height: 72px; border-radius: 50%;
      background: var(--green-bg); color: var(--green);
      display: flex; align-items: center; justify-content: center; margin-bottom: 18px;
    }
    .success-circle svg { width: 34px; height: 34px; }
    
    /* ── TOGGLE ── */
    .toggle {
      width: 42px; height: 24px; border-radius: 12px;
      display: inline-block; position: relative; flex-shrink: 0; cursor: pointer;
    }
    .toggle input { display: none; }
    .toggle-track {
      width: 100%; height: 100%; border-radius: 12px;
      background: var(--border-med); transition: background .2s;
    }
    .toggle input:checked ~ .toggle-track { background: var(--blue); }
    .toggle-thumb {
      position: absolute; top: 3px; left: 3px;
      width: 18px; height: 18px; border-radius: 50%;
      background: #fff; box-shadow: 0 1px 3px rgba(0,0,0,.2);
      transition: transform .2s;
    }
    .toggle input:checked ~ .toggle-thumb { transform: translateX(18px); }
    
    /* ── DETAIL HEADER ── */
    .detail-header {
      background: var(--surface); padding: 16px;
      border-bottom: 1px solid var(--border); flex-shrink: 0;
    }
    .detail-pill {
      display: inline-flex; align-items: center; gap: 6px;
      font-size: 11px; font-weight: 500;
      padding: 4px 12px; border-radius: 20px; margin-bottom: 10px;
    }
    .detail-pill svg { width: 13px; height: 13px; }
    .detail-name { font-size: 20px; font-weight: 600; letter-spacing: -0.3px; }
    .detail-company { font-size: 13px; color: var(--text-2); margin-top: 2px; }
    
    /* ── INSTALL BANNER ── */
    .install-banner {
      background: var(--blue); color: #fff;
      padding: 12px 16px; display: flex; align-items: center; gap: 12px;
      cursor: pointer; flex-shrink: 0;
    }
    .install-banner svg { width: 20px; height: 20px; flex-shrink: 0; }
    .install-text { flex: 1; font-size: 13px; font-weight: 500; }
    .install-sub { font-size: 11px; opacity: .75; }
    .install-close { font-size: 20px; line-height: 1; opacity: .7; padding: 4px; }
    
    /* ── FORM INPUTS ── */
    .input-field {
      width: 100%; padding: 13px 14px;
      border: 1px solid var(--border-med); border-radius: var(--r-sm);
      font-size: 15px; color: var(--text);
      background: var(--surface); font-family: var(--font);
      outline: none; margin-bottom: 12px;
    }
    .input-field:focus { border-color: var(--blue); }
    .input-label { font-size: 13px; font-weight: 500; color: var(--text-2); margin-bottom: 6px; display: block; }
    textarea.input-field { min-height: 90px; resize: none; }
    
    /* ── UTILITY ── */
    .mt-8 { margin-top: 8px; }
    .mt-16 { margin-top: 16px; }
    .mb-0 { margin-bottom: 0; }
    </style>
    </head>
    <body>
    <div id="app">
    
      <!-- ═══════════════════════════════════════════
           INSTALL BANNER (iOS hint)
      ═══════════════════════════════════════════ -->
      <div class="install-banner" id="install-banner" style="display:none">
        <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><path d="M12 2v13m0 0-3-3m3 3 3-3M3 17v2a2 2 0 0 0 2 2h14a2 2 0 0 0 2-2v-2"/></svg>
        <div>
          <div class="install-text">Installa PolizzeApp</div>
          <div class="install-sub">Tocca <strong>Condividi</strong> → <strong>Aggiungi a Home</strong></div>
        </div>
        <span class="install-close" onclick="document.getElementById('install-banner').style.display='none'">×</span>
      </div>

      <!-- ═══════════════════════════════════════════
           OCR SPINNER OVERLAY
      ═══════════════════════════════════════════ -->
      <div class="ocr-overlay" id="ocr-overlay">
        <div class="ocr-box">
          <div class="ocr-spin"></div>
          <div class="ocr-text">Lettura fattura…</div>
        </div>
      </div>

      <!-- ═══════════════════════════════════════════
           SCREEN: ONBOARDING
      ═══════════════════════════════════════════ -->
      <div class="screen active" id="s-onboarding">
        <div class="status-spacer" style="background:var(--bg)"></div>
        <div class="ob-screen">
          <div class="ob-hero">
            <div class="ob-logo">
              <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8"><path d="M12 22s8-4 8-10V5l-8-3-8 3v7c0 6 8 10 8 10z"/></svg>
            </div>
            <div class="ob-title">Le tue spese,<br>finalmente ordinate</div>
            <div class="ob-sub">Cassa malati, RC, terzo pilastro e fatture in un unico posto — senza login multipli.</div>
            <div class="ob-features">
              <div class="ob-feat">
                <div class="ob-feat-icon ic-health"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><path d="M22 12h-4l-3 9L9 3l-3 9H2"/></svg></div>
                <div><div class="ob-feat-title">Scansiona le fatture</div><div class="ob-feat-desc">Fotografa il PDF, è tutto salvato</div></div>
              </div>
              <div class="ob-feat">
                <div class="ob-feat-icon ic-rc"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><rect x="3" y="4" width="18" height="18" rx="2"/><line x1="16" y1="2" x2="16" y2="6"/><line x1="8" y1="2" x2="8" y2="6"/><line x1="3" y1="10" x2="21" y2="10"/></svg></div>
                <div><div class="ob-feat-title">Scadenze automatiche</div><div class="ob-feat-desc">Notifiche prima che sia tardi</div></div>
              </div>
              <div class="ob-feat">
                <div class="ob-feat-icon ic-pillar"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><line x1="18" y1="20" x2="18" y2="10"/><line x1="12" y1="20" x2="12" y2="4"/><line x1="6" y1="20" x2="6" y2="14"/></svg></div>
                <div><div class="ob-feat-title">Statistiche premi</div><div class="ob-feat-desc">Quanto spendi ogni mese</div></div>
              </div>
            </div>
          </div>
          <div class="ob-footer">
            <button class="btn-blue" onclick="go('s-home')">Inizia — è gratis</button>
            <button class="btn-ghost" onclick="go('s-home')" style="margin-top:10px">Ho già un account</button>
          </div>
        </div>
      </div>
    
      <!-- ═══════════════════════════════════════════
           SCREEN: HOME (POLIZZE)
      ═══════════════════════════════════════════ -->
      <div class="screen" id="s-home">
        <div class="status-spacer"></div>
        <div class="content">
          <div style="font-size:22px;font-weight:600;letter-spacing:-0.3px;margin-bottom:2px">Le mie spese</div>
          <div id="home-subtitle" style="font-size:13px;color:var(--text-2);margin-bottom:16px">Nessuna spesa ancora</div>
    
          <!-- summary shown when policies exist -->
          <div id="home-summary" style="display:none">
            <div class="summary-card" onclick="go('s-stats')">
              <div class="sum-left">
                <div class="sum-num" id="total-monthly">CHF 0</div>
                <div class="sum-label">Spese mensili totali</div>
              </div>
              <div class="sum-btn">
                <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><line x1="18" y1="20" x2="18" y2="10"/><line x1="12" y1="20" x2="12" y2="4"/><line x1="6" y1="20" x2="6" y2="14"/></svg>
                Statistiche
              </div>
            </div>
            <div class="section-label">Le mie spese</div>
          </div>
    
          <!-- empty state -->
          <div id="home-empty" class="empty-state">
            <div class="empty-icon">
              <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.5"><path d="M12 22s8-4 8-10V5l-8-3-8 3v7c0 6 8 10 8 10z"/></svg>
            </div>
            <div class="empty-title">Nessuna spesa</div>
            <div class="empty-sub">Aggiungi la tua prima spesa toccando il pulsante + in basso a destra.</div>
          </div>
    
          <!-- policy list populated by JS -->
          <div id="policy-list"></div>
        </div>
    
        <!-- FAB -->
        <button class="add-fab" onclick="go('s-add-polizza')" aria-label="Aggiungi spesa">
          <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.5"><line x1="12" y1="5" x2="12" y2="19"/><line x1="5" y1="12" x2="19" y2="12"/></svg>
        </button>
    
        <div class="tab-bar">
          <div class="tab-item active">
            <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><path d="M21 12V7H5a2 2 0 0 1 0-4h14v4"/><path d="M3 5v14a2 2 0 0 0 2 2h16v-5"/><path d="M18 12a2 2 0 0 0 0 4h4v-4z"/></svg>
            Spese
          </div>
          <div class="tab-item" onclick="go('s-fatture')">
            <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><path d="M14 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V8z"/><polyline points="14,2 14,8 20,8"/><line x1="16" y1="13" x2="8" y2="13"/><line x1="16" y1="17" x2="8" y2="17"/></svg>
            Fatture
          </div>
          <div class="tab-item" onclick="go('s-stats')">
            <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><line x1="18" y1="20" x2="18" y2="10"/><line x1="12" y1="20" x2="12" y2="4"/><line x1="6" y1="20" x2="6" y2="14"/></svg>
            Statistiche
          </div>
          <div class="tab-item" onclick="go('s-profilo')">
            <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><path d="M20 21v-2a4 4 0 0 0-4-4H8a4 4 0 0 0-4 4v2"/><circle cx="12" cy="7" r="4"/></svg>
            Profilo
          </div>
        </div>
      </div>
    
      <!-- ═══════════════════════════════════════════
           SCREEN: AGGIUNGI POLIZZA
      ═══════════════════════════════════════════ -->
      <div class="screen" id="s-add-polizza">
        <div class="status-spacer"></div>
        <div class="nav-bar">
          <span class="nav-back" onclick="go('s-home')">
            <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><polyline points="15,18 9,12 15,6"/></svg>
            Annulla
          </span>
          <span class="nav-title">Nuova spesa</span>
          <span></span>
        </div>
        <div class="content">
          <div class="section-label">Categoria</div>
          <div class="card-group" id="cat-grid"></div>
        </div>
      </div>
    
      <!-- ═══════════════════════════════════════════
           SCREEN: FORM POLIZZA
      ═══════════════════════════════════════════ -->
      <div class="screen" id="s-form-polizza">
        <div class="status-spacer"></div>
        <div class="nav-bar">
          <span class="nav-back" onclick="go('s-add-polizza')">
            <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><polyline points="15,18 9,12 15,6"/></svg>
            Indietro
          </span>
          <span class="nav-title" id="form-title">Nuova spesa</span>
          <span></span>
        </div>
        <div class="content">
          <label class="input-label" id="f-company-label">Compagnia assicurativa</label>
          <input class="input-field" id="f-company" type="text" placeholder="es. CSS, AXA, Zurich...">
          <datalist id="insurer-list"></datalist>
          <label class="input-label">Importo (CHF)</label>
          <input class="input-field" id="f-price" type="number" inputmode="decimal" placeholder="0.00" oninput="updateFreqHint()">
          <label class="input-label">Frequenza</label>
          <select class="input-field" id="f-freq" onchange="updateFreqHint()">
            <option value="mensile">Mensile</option>
            <option value="trimestrale">Trimestrale</option>
            <option value="annuale">Annuale</option>
          </select>
          <div id="f-freq-hint" style="font-size:12px;color:var(--blue-text);background:var(--blue-bg);border-radius:8px;padding:9px 11px;margin:-6px 0 14px;display:none"></div>
          <div id="f-num-wrap">
            <label class="input-label">Numero polizza</label>
            <input class="input-field" id="f-num" type="text" placeholder="es. CH-2025-12345">
          </div>
          <label class="input-label" id="f-renew-label">Data rinnovo</label>
          <input class="input-field" id="f-renew" type="date">
          <label class="input-label">Membro famiglia (opzionale)</label>
          <input class="input-field" id="f-member" type="text" placeholder="es. Io, Coniuge, Figlio...">
          <datalist id="member-list"></datalist>
          <label class="input-label">Email compagnia / broker (opzionale)</label>
          <input class="input-field" id="f-email" type="email" placeholder="es. info@css.ch">
          <label class="input-label">Telefono assistenza (opzionale)</label>
          <input class="input-field" id="f-phone" type="tel" placeholder="es. 0800 11 22 33">
          <label class="input-label">Note (opzionale)</label>
          <textarea class="input-field" id="f-notes" placeholder="Franchigia, copertura, dettagli..."></textarea>
          <button class="btn-primary" onclick="savePolizza()">Salva spesa</button>
        </div>
      </div>
    
      <!-- ═══════════════════════════════════════════
           SCREEN: DETTAGLIO POLIZZA
      ═══════════════════════════════════════════ -->
      <div class="screen" id="s-detail">
        <div class="status-spacer"></div>
        <div class="nav-bar">
          <span class="nav-back" onclick="go('s-home')">
            <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><polyline points="15,18 9,12 15,6"/></svg>
            Indietro
          </span>
          <span class="nav-title"></span>
          <span class="nav-action" onclick="deleteCurrentPolicy()" style="color:var(--red)">Elimina</span>
        </div>
        <div id="detail-header-slot" class="detail-header"></div>
        <div class="content">
          <div class="section-label">Dettagli</div>
          <div id="detail-info" class="info-group"></div>
          <div class="section-label mt-16">Documenti PDF</div>
          <div id="detail-docs" class="info-group"></div>
          <div class="upload-area mt-8" style="margin-bottom:0">
            <input type="file" accept="application/pdf,image/*" capture="environment" onchange="handleDocUpload(event)">
            <div class="upload-icon"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.5"><polyline points="16,16 12,12 8,16"/><line x1="12" y1="12" x2="12" y2="21"/><path d="M20.39 18.39A5 5 0 0 0 18 9h-1.26A8 8 0 1 0 3 16.3"/></svg></div>
            <div class="upload-title">Carica PDF o foto fattura</div>
            <div class="upload-sub">Tocca per aprire Fotocamera o File</div>
          </div>
          <div id="detail-contact-actions"></div>
          <div id="detail-disdetta"></div>
          <div id="detail-pillar-chart-wrap" style="display:none">
            <div class="section-label mt-16">Crescita stimata</div>
            <div class="bar-section">
              <svg id="detail-pillar-chart" viewBox="0 0 300 140" style="width:100%;height:140px;display:block"></svg>
              <div id="detail-pillar-info" style="font-size:12px;color:var(--text-2);margin-top:8px"></div>
              <button class="btn-ghost mt-8" onclick="go('s-calc3')">Modifica ipotesi nel calcolatore</button>
            </div>
          </div>
        </div>
      </div>
    
      <!-- ═══════════════════════════════════════════
           SCREEN: FATTURE
      ═══════════════════════════════════════════ -->
      <div class="screen" id="s-fatture">
        <div class="status-spacer"></div>
        <div class="nav-bar">
          <span></span>
          <span class="nav-title">Fatture</span>
          <span class="nav-action" onclick="go('s-upload-fattura')">+ Nuova</span>
        </div>
        <div class="content">
          <div id="fatture-empty" class="empty-state">
            <div class="empty-icon">
              <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.5"><path d="M14 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V8z"/><polyline points="14,2 14,8 20,8"/></svg>
            </div>
            <div class="empty-title">Nessuna fattura</div>
            <div class="empty-sub">Scansiona o carica la tua prima fattura con il pulsante + in alto a destra.</div>
          </div>
          <div id="fatture-da-pagare" style="display:none">
            <div class="section-label">Da pagare</div>
            <div id="list-da-pagare"></div>
          </div>
          <div id="fatture-pagate" style="display:none">
            <div class="section-label mt-16">Pagate</div>
            <div id="list-pagate"></div>
          </div>
        </div>
        <div class="tab-bar">
          <div class="tab-item" onclick="go('s-home')">
            <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><path d="M21 12V7H5a2 2 0 0 1 0-4h14v4"/><path d="M3 5v14a2 2 0 0 0 2 2h16v-5"/><path d="M18 12a2 2 0 0 0 0 4h4v-4z"/></svg>
            Spese
          </div>
          <div class="tab-item active">
            <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><path d="M14 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V8z"/><polyline points="14,2 14,8 20,8"/></svg>
            Fatture
          </div>
          <div class="tab-item" onclick="go('s-stats')">
            <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><line x1="18" y1="20" x2="18" y2="10"/><line x1="12" y1="20" x2="12" y2="4"/><line x1="6" y1="20" x2="6" y2="14"/></svg>
            Statistiche
          </div>
          <div class="tab-item" onclick="go('s-profilo')">
            <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><path d="M20 21v-2a4 4 0 0 0-4-4H8a4 4 0 0 0-4 4v2"/><circle cx="12" cy="7" r="4"/></svg>
            Profilo
          </div>
        </div>
      </div>
    
      <!-- ═══════════════════════════════════════════
           SCREEN: UPLOAD FATTURA
      ═══════════════════════════════════════════ -->
      <div class="screen" id="s-upload-fattura">
        <div class="status-spacer"></div>
        <div class="nav-bar">
          <span class="nav-back" onclick="go('s-fatture')">
            <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><polyline points="15,18 9,12 15,6"/></svg>
            Annulla
          </span>
          <span class="nav-title">Nuova fattura</span>
          <span></span>
        </div>
        <div class="content">
          <div class="upload-area">
            <input type="file" accept="application/pdf,image/*" capture="environment" onchange="handleFatturaUpload(event)">
            <div class="upload-icon"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.5"><polyline points="16,16 12,12 8,16"/><line x1="12" y1="12" x2="12" y2="21"/><path d="M20.39 18.39A5 5 0 0 0 18 9h-1.26A8 8 0 1 0 3 16.3"/></svg></div>
            <div class="upload-title">Scansiona o carica PDF</div>
            <div class="upload-sub">Apri fotocamera o scegli dal file</div>
          </div>
          <div class="section-label">Oppure inserisci manualmente</div>
          <label class="input-label">Compagnia</label>
          <input class="input-field" id="fat-company" type="text" placeholder="es. CSS, AXA...">
          <label class="input-label">Importo (CHF)</label>
          <input class="input-field" id="fat-amount" type="number" inputmode="decimal" placeholder="0.00">
          <label class="input-label">Scadenza</label>
          <input class="input-field" id="fat-due" type="date">
          <button class="btn-primary" onclick="saveFattura()">Salva fattura</button>
        </div>
      </div>
    
      <!-- ═══════════════════════════════════════════
           SCREEN: STATISTICHE
      ═══════════════════════════════════════════ -->
      <div class="screen" id="s-stats">
        <div class="status-spacer"></div>
        <div class="nav-bar">
          <span></span>
          <span class="nav-title">Statistiche</span>
          <span></span>
        </div>
        <div class="content">
          <div id="stats-empty" class="empty-state">
            <div class="empty-icon">
              <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.5"><line x1="18" y1="20" x2="18" y2="10"/><line x1="12" y1="20" x2="12" y2="4"/><line x1="6" y1="20" x2="6" y2="14"/></svg>
            </div>
            <div class="empty-title">Nessun dato ancora</div>
            <div class="empty-sub">Aggiungi le tue spese per vedere le statistiche.</div>
            <button class="btn-blue" onclick="go('s-add-polizza')">Aggiungi spesa</button>
          </div>
          <div id="stats-content" style="display:none">
            <div class="stat-hero">
              <div class="stat-num" id="stats-annual">CHF 0</div>
              <div class="stat-label">Spesa annuale stimata</div>
            </div>
            <div class="stat-grid">
              <div class="stat-mini">
                <div class="stat-mini-num" id="stats-monthly">CHF 0</div>
                <div class="stat-mini-label">al mese</div>
              </div>
              <div class="stat-mini">
                <div class="stat-mini-num" id="stats-count">0</div>
                <div class="stat-mini-label">spese attive</div>
              </div>
            </div>
            <div class="stat-grid">
              <div class="stat-mini">
                <div class="stat-mini-num" id="stats-versato">CHF 0</div>
                <div class="stat-mini-label">versato complessivo (fatture pagate)</div>
              </div>
              <div class="stat-mini">
                <div class="stat-mini-num" id="stats-dapagare">CHF 0</div>
                <div class="stat-mini-label">ancora da pagare</div>
              </div>
            </div>
            <div class="bar-section">
              <div class="bar-section-title">Distribuzione spese</div>
              <div style="display:flex;align-items:center;gap:20px;margin-top:6px">
                <svg id="stats-pie" viewBox="0 0 100 100" style="width:150px;height:150px;flex-shrink:0"></svg>
                <div id="stats-pie-legend" style="flex:1;min-width:0"></div>
              </div>
            </div>
            <div class="bar-section">
              <div class="bar-section-title">Fatture — totale registrato</div>
              <div id="stats-fatture-total" style="font-size:22px;font-weight:600;padding:4px 0 8px"></div>
              <div id="stats-fatture-detail" style="font-size:13px;color:var(--text-2)"></div>
            </div>
          </div>
        </div>
        <div class="tab-bar">
          <div class="tab-item" onclick="go('s-home')">
            <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><path d="M21 12V7H5a2 2 0 0 1 0-4h14v4"/><path d="M3 5v14a2 2 0 0 0 2 2h16v-5"/><path d="M18 12a2 2 0 0 0 0 4h4v-4z"/></svg>
            Spese
          </div>
          <div class="tab-item" onclick="go('s-fatture')">
            <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><path d="M14 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V8z"/><polyline points="14,2 14,8 20,8"/></svg>
            Fatture
          </div>
          <div class="tab-item active">
            <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><line x1="18" y1="20" x2="18" y2="10"/><line x1="12" y1="20" x2="12" y2="4"/><line x1="6" y1="20" x2="6" y2="14"/></svg>
            Statistiche
          </div>
          <div class="tab-item" onclick="go('s-profilo')">
            <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><path d="M20 21v-2a4 4 0 0 0-4-4H8a4 4 0 0 0-4 4v2"/><circle cx="12" cy="7" r="4"/></svg>
            Profilo
          </div>
        </div>
      </div>
    
      <!-- ═══════════════════════════════════════════
           SCREEN: PROFILO
      ═══════════════════════════════════════════ -->
      <div class="screen" id="s-profilo">
        <div class="status-spacer"></div>
        <div class="profile-header">
          <div class="avatar">👤</div>
          <div class="profile-name-text">Il mio profilo</div>
          <div class="profile-email" id="profilo-email">Utente</div>
          <div class="plan-pill">
            <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><polygon points="12,2 15.09,8.26 22,9.27 17,14.14 18.18,21.02 12,17.77 5.82,21.02 7,14.14 2,9.27 8.91,8.26 12,2"/></svg>
            Piano gratuito
          </div>
        </div>
        <div class="content">
          <div class="section-label">Strumenti</div>
          <div class="card-group">
            <div class="card-row" onclick="go('s-scadenze')">
              <div class="row-icon ic-rc"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><rect x="3" y="4" width="18" height="18" rx="2"/><line x1="16" y1="2" x2="16" y2="6"/><line x1="8" y1="2" x2="8" y2="6"/><line x1="3" y1="10" x2="21" y2="10"/></svg></div>
              <div class="row-main"><div class="row-title">Scadenze</div></div>
              <div class="row-chevron"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><polyline points="9,18 15,12 9,6"/></svg></div>
            </div>
            <div class="card-row" onclick="go('s-contatti')">
              <div class="row-icon ic-home"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><path d="M22 16.92v3a2 2 0 0 1-2.18 2 19.79 19.79 0 0 1-8.63-3.07A19.5 19.5 0 0 1 4.69 9.81a19.79 19.79 0 0 1-3.07-8.67A2 2 0 0 1 3.6 1h3a2 2 0 0 1 2 1.72c.127.96.361 1.903.7 2.81a2 2 0 0 1-.45 2.11L7.91 8.6a16 16 0 0 0 5.49 5.49l.96-.96a2 2 0 0 1 2.11-.45c.907.339 1.85.573 2.81.7A2 2 0 0 1 21 15.4v1.52z"/></svg></div>
              <div class="row-main"><div class="row-title">Contatti assicurazioni</div></div>
              <div class="row-chevron"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><polyline points="9,18 15,12 9,6"/></svg></div>
            </div>
            <div class="card-row" onclick="go('s-calc3')">
              <div class="row-icon ic-pillar"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><line x1="18" y1="20" x2="18" y2="10"/><line x1="12" y1="20" x2="12" y2="4"/><line x1="6" y1="20" x2="6" y2="14"/></svg></div>
              <div class="row-main"><div class="row-title">Calcolatore 3° pilastro</div></div>
              <div class="row-chevron"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><polyline points="9,18 15,12 9,6"/></svg></div>
            </div>
            <div class="card-row" onclick="go('s-famiglia')">
              <div class="row-icon ic-home"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><path d="M17 21v-2a4 4 0 0 0-4-4H5a4 4 0 0 0-4 4v2"/><circle cx="9" cy="7" r="4"/><path d="M23 21v-2a4 4 0 0 0-3-3.87"/><path d="M16 3.13a4 4 0 0 1 0 7.75"/></svg></div>
              <div class="row-main"><div class="row-title">Spese per familiare</div></div>
              <div class="row-chevron"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><polyline points="9,18 15,12 9,6"/></svg></div>
            </div>
          </div>
          <div class="section-label">App</div>
          <div class="card-group">
            <div class="card-row" onclick="go('s-notifiche')">
              <div class="row-icon ic-pillar"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><path d="M18 8A6 6 0 0 0 6 8c0 7-3 9-3 9h18s-3-2-3-9"/><path d="M13.73 21a2 2 0 0 1-3.46 0"/></svg></div>
              <div class="row-main"><div class="row-title">Notifiche</div></div>
              <div class="row-chevron"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><polyline points="9,18 15,12 9,6"/></svg></div>
            </div>
            <div class="card-row" onclick="go('s-privacy')">
              <div class="row-icon ic-grey"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><rect x="3" y="11" width="18" height="11" rx="2"/><path d="M7 11V7a5 5 0 0 1 10 0v4"/></svg></div>
              <div class="row-main"><div class="row-title">Privacy e sicurezza</div></div>
              <div class="row-chevron"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><polyline points="9,18 15,12 9,6"/></svg></div>
            </div>
            <div class="card-row" onclick="resetAll()">
              <div class="row-icon ic-red"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><path d="M9 21H5a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2h4"/><polyline points="16,17 21,12 16,7"/><line x1="21" y1="12" x2="9" y2="12"/></svg></div>
              <div class="row-main"><div class="row-title" style="color:var(--red)">Cancella tutti i dati</div></div>
            </div>
          </div>
          <div style="text-align:center;font-size:11px;color:var(--text-3);font-family:var(--mono);margin-top:8px">Le mie spese · v1.0</div>
        </div>
        <div class="tab-bar">
          <div class="tab-item" onclick="go('s-home')">
            <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><path d="M21 12V7H5a2 2 0 0 1 0-4h14v4"/><path d="M3 5v14a2 2 0 0 0 2 2h16v-5"/><path d="M18 12a2 2 0 0 0 0 4h4v-4z"/></svg>
            Spese
          </div>
          <div class="tab-item" onclick="go('s-fatture')">
            <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><path d="M14 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V8z"/><polyline points="14,2 14,8 20,8"/></svg>
            Fatture
          </div>
          <div class="tab-item" onclick="go('s-stats')">
            <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><line x1="18" y1="20" x2="18" y2="10"/><line x1="12" y1="20" x2="12" y2="4"/><line x1="6" y1="20" x2="6" y2="14"/></svg>
            Statistiche
          </div>
          <div class="tab-item active">
            <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><path d="M20 21v-2a4 4 0 0 0-4-4H8a4 4 0 0 0-4 4v2"/><circle cx="12" cy="7" r="4"/></svg>
            Profilo
          </div>
        </div>
      </div>
    
      <!-- ═══════════════════════════════════════════
           SCREEN: SCADENZE
      ═══════════════════════════════════════════ -->
      <div class="screen" id="s-scadenze">
        <div class="status-spacer"></div>
        <div class="nav-bar">
          <span class="nav-back" onclick="go('s-profilo')">
            <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><polyline points="15,18 9,12 15,6"/></svg>
            Profilo
          </span>
          <span class="nav-title">Scadenze</span>
          <span></span>
        </div>
        <div class="content">
          <div id="scadenze-empty" class="empty-state">
            <div class="empty-icon"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.5"><rect x="3" y="4" width="18" height="18" rx="2"/><line x1="16" y1="2" x2="16" y2="6"/><line x1="8" y1="2" x2="8" y2="6"/><line x1="3" y1="10" x2="21" y2="10"/></svg></div>
            <div class="empty-title">Nessuna scadenza</div>
            <div class="empty-sub">Le scadenze appariranno qui quando aggiungi spese con una data di scadenza.</div>
          </div>
          <div id="scadenze-list" class="info-group" style="display:none"></div>
        </div>
      </div>

      <!-- ═══════════════════════════════════════════
           SCREEN: CONTATTI ASSICURAZIONI
      ═══════════════════════════════════════════ -->
      <div class="screen" id="s-contatti">
        <div class="status-spacer"></div>
        <div class="nav-bar">
          <span class="nav-back" onclick="go('s-profilo')">
            <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><polyline points="15,18 9,12 15,6"/></svg>
            Profilo
          </span>
          <span class="nav-title">Contatti</span>
          <span></span>
        </div>
        <div class="content">
          <div id="contatti-empty" class="empty-state">
            <div class="empty-icon"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.5"><path d="M22 16.92v3a2 2 0 0 1-2.18 2 19.79 19.79 0 0 1-8.63-3.07A19.5 19.5 0 0 1 4.69 9.81a19.79 19.79 0 0 1-3.07-8.67A2 2 0 0 1 3.6 1h3a2 2 0 0 1 2 1.72c.127.96.361 1.903.7 2.81a2 2 0 0 1-.45 2.11L7.91 8.6a16 16 0 0 0 5.49 5.49l.96-.96a2 2 0 0 1 2.11-.45c.907.339 1.85.573 2.81.7A2 2 0 0 1 21 15.4v1.52z"/></svg></div>
            <div class="empty-title">Nessun contatto</div>
            <div class="empty-sub">Aggiungi email o telefono alle tue spese per trovarli qui.</div>
          </div>
          <div id="contatti-list"></div>
        </div>
      </div>

      <!-- ═══════════════════════════════════════════
           SCREEN: CALCOLATORE 3° PILASTRO
      ═══════════════════════════════════════════ -->
      <div class="screen" id="s-calc3">
        <div class="status-spacer"></div>
        <div class="nav-bar">
          <span class="nav-back" onclick="go('s-profilo')">
            <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><polyline points="15,18 9,12 15,6"/></svg>
            Profilo
          </span>
          <span class="nav-title">Calcolatore 3° pilastro</span>
          <span></span>
        </div>
        <div class="content">
          <div class="alert-banner">
            <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><circle cx="12" cy="12" r="10"/><line x1="12" y1="16" x2="12" y2="12"/><line x1="12" y1="8" x2="12.01" y2="8"/></svg>
            <div>Versamento massimo annuo 3a con cassa pensione: <strong>CHF 7'258</strong> (senza 2° pilastro: 20% del reddito, max CHF 36'288). Importi 2025, verifica gli aggiornamenti annuali.</div>
          </div>
          <label class="input-label">Capitale attuale (CHF)</label>
          <input class="input-field" id="c3-capital" type="number" inputmode="decimal" placeholder="0">
          <label class="input-label">Versamento annuo (CHF)</label>
          <input class="input-field" id="c3-annual" type="number" inputmode="decimal" placeholder="7258" value="7258">
          <label class="input-label">Anni fino al pensionamento</label>
          <input class="input-field" id="c3-years" type="number" inputmode="numeric" placeholder="es. 25">
          <label class="input-label">Rendimento annuo stimato (%)</label>
          <input class="input-field" id="c3-rate" type="number" inputmode="decimal" placeholder="es. 2" value="2">
          <button class="btn-primary" onclick="calcPillar3()">Calcola</button>
          <div id="c3-result" style="display:none">
            <div class="stat-hero mt-16">
              <div class="stat-num" id="c3-final">CHF 0</div>
              <div class="stat-label">Capitale stimato al pensionamento</div>
            </div>
            <div class="stat-grid">
              <div class="stat-mini">
                <div class="stat-mini-num" id="c3-versato">CHF 0</div>
                <div class="stat-mini-label">totale versato</div>
              </div>
              <div class="stat-mini">
                <div class="stat-mini-num" id="c3-interessi">CHF 0</div>
                <div class="stat-mini-label">interessi/rendita stimata</div>
              </div>
            </div>
            <div class="section-label mt-16">Scala di previsione</div>
            <div id="c3-table" class="info-group"></div>
          </div>
        </div>
      </div>

      <!-- ═══════════════════════════════════════════
           SCREEN: SPESE PER FAMILIARE
      ═══════════════════════════════════════════ -->
      <div class="screen" id="s-famiglia">
        <div class="status-spacer"></div>
        <div class="nav-bar">
          <span class="nav-back" onclick="go('s-profilo')">
            <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><polyline points="15,18 9,12 15,6"/></svg>
            Profilo
          </span>
          <span class="nav-title">Spese per familiare</span>
          <span></span>
        </div>
        <div class="content">
          <div id="famiglia-empty" class="empty-state" style="display:none">
            <div class="empty-icon"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.5"><path d="M17 21v-2a4 4 0 0 0-4-4H5a4 4 0 0 0-4 4v2"/><circle cx="9" cy="7" r="4"/><path d="M23 21v-2a4 4 0 0 0-3-3.87"/><path d="M16 3.13a4 4 0 0 1 0 7.75"/></svg></div>
            <div class="empty-title">Nessuna spesa</div>
            <div class="empty-sub">Aggiungi delle spese per vedere la distribuzione tra i familiari.</div>
          </div>
          <div id="famiglia-content" style="display:none">
            <div class="bar-section">
              <div class="bar-section-title">Distribuzione per membro famiglia</div>
              <div id="stats-family"></div>
            </div>
          </div>
        </div>
      </div>

      <!-- ═══════════════════════════════════════════
           SCREEN: DETTAGLIO FAMILIARE
      ═══════════════════════════════════════════ -->
      <div class="screen" id="s-famiglia-detail">
        <div class="status-spacer"></div>
        <div class="nav-bar">
          <span class="nav-back" onclick="go('s-famiglia')">
            <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><polyline points="15,18 9,12 15,6"/></svg>
            Famiglia
          </span>
          <span class="nav-title" id="famiglia-detail-name">Familiare</span>
          <span></span>
        </div>
        <div class="content">
          <div class="stat-hero">
            <div class="stat-num" id="famiglia-detail-total">CHF 0</div>
            <div class="stat-label">Spesa mensile totale</div>
          </div>
          <div class="section-label mt-16">Spese</div>
          <div id="famiglia-detail-list"></div>
        </div>
      </div>

      <!-- ═══════════════════════════════════════════
           SCREEN: LETTERA DI DISDETTA (LAMal)
      ═══════════════════════════════════════════ -->
      <div class="screen" id="s-disdetta">
        <div class="status-spacer"></div>
        <div class="nav-bar">
          <span class="nav-back" onclick="go('s-detail')">
            <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><polyline points="15,18 9,12 15,6"/></svg>
            Indietro
          </span>
          <span class="nav-title">Lettera di disdetta</span>
          <span></span>
        </div>
        <div class="content">
          <div class="alert-banner">
            <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><circle cx="12" cy="12" r="10"/><line x1="12" y1="16" x2="12" y2="12"/><line x1="12" y1="8" x2="12.01" y2="8"/></svg>
            <div>Per la LAMal la disdetta va inviata alla cassa malati per posta con <strong>lettera firmata</strong> (autografa) entro fine novembre, oppure via email se l'assicuratore lo consente. Qui sotto trovi un testo pronto da copiare o inviare.</div>
          </div>
          <label class="input-label">Testo della lettera (modificabile)</label>
          <textarea class="input-field" id="disdetta-text" style="min-height:220px"></textarea>
          <button class="btn-blue" onclick="sendDisdettaEmail()">Invia via email</button>
          <button class="btn-ghost" onclick="copyDisdettaText()">Copia testo</button>
        </div>
      </div>

      <!-- NOTIFICHE -->
      <div class="screen" id="s-notifiche">
        <div class="status-spacer"></div>
        <div class="nav-bar">
          <span class="nav-back" onclick="go('s-profilo')">
            <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><polyline points="15,18 9,12 15,6"/></svg>
            Profilo
          </span>
          <span class="nav-title">Notifiche</span>
          <span></span>
        </div>
        <div class="content">
          <div class="section-label">Scadenze</div>
          <div class="info-group">
            <div class="info-row"><span class="info-label">30 giorni prima</span><label class="toggle"><input type="checkbox" checked><div class="toggle-track"></div><div class="toggle-thumb"></div></label></div>
            <div class="info-row"><span class="info-label">7 giorni prima</span><label class="toggle"><input type="checkbox" checked><div class="toggle-track"></div><div class="toggle-thumb"></div></label></div>
            <div class="info-row"><span class="info-label">Il giorno stesso</span><label class="toggle"><input type="checkbox"><div class="toggle-track"></div><div class="toggle-thumb"></div></label></div>
          </div>
          <div class="section-label mt-16">Fatture</div>
          <div class="info-group">
            <div class="info-row"><span class="info-label">Nuova fattura</span><label class="toggle"><input type="checkbox" checked><div class="toggle-track"></div><div class="toggle-thumb"></div></label></div>
            <div class="info-row"><span class="info-label">Pagamento in scadenza</span><label class="toggle"><input type="checkbox" checked><div class="toggle-track"></div><div class="toggle-thumb"></div></label></div>
          </div>
        </div>
      </div>
    
      <!-- PRIVACY -->
      <div class="screen" id="s-privacy">
        <div class="status-spacer"></div>
        <div class="nav-bar">
          <span class="nav-back" onclick="go('s-profilo')">
            <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><polyline points="15,18 9,12 15,6"/></svg>
            Profilo
          </span>
          <span class="nav-title">Privacy e sicurezza</span>
          <span></span>
        </div>
        <div class="content">
          <div class="section-label">Sicurezza</div>
          <div class="info-group">
            <div class="info-row"><span class="info-label">Biometrico (Face ID)</span><label class="toggle"><input type="checkbox" checked><div class="toggle-track"></div><div class="toggle-thumb"></div></label></div>
            <div class="info-row"><span class="info-label">Cifratura documenti</span><span class="info-val ok">Attiva</span></div>
          </div>
          <div class="section-label mt-16">I tuoi dati</div>
          <div class="info-group">
            <div class="info-row"><span class="info-label">Archiviazione</span><span class="info-val">Solo locale</span></div>
            <div class="info-row"><span class="info-label">Dati condivisi</span><span class="info-val ok">Nessuno</span></div>
          </div>
          <div style="background:var(--green-bg);border-radius:var(--r-sm);padding:14px;font-size:13px;color:var(--green-text);line-height:1.6;margin-top:12px">
            I tuoi PDF sono salvati solo sul tuo dispositivo. L'app non invia dati a server esterni.
          </div>
        </div>
      </div>
    
      <!-- SUCCESS -->
      <div class="screen" id="s-success">
        <div class="status-spacer" style="background:var(--bg)"></div>
        <div class="success-center">
          <div class="success-circle">
            <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.5"><polyline points="20,6 9,17 4,12"/></svg>
          </div>
          <div style="font-size:20px;font-weight:600;margin-bottom:8px">Salvato!</div>
          <div style="font-size:14px;color:var(--text-2);line-height:1.6;margin-bottom:28px">I dati sono stati registrati correttamente.</div>
          <button class="btn-blue" onclick="go('s-home')">Torna alla home</button>
        </div>
      </div>
    
    </div><!-- end #app -->
    
    <script>
    // ═══════════════════════════════════════════
    // STATE — persisted in localStorage
    // ═══════════════════════════════════════════
    const DB = {
      save(key, val) { try { localStorage.setItem('papp_'+key, JSON.stringify(val)); } catch(e){} },
      load(key, def) { try { const v = localStorage.getItem('papp_'+key); return v ? JSON.parse(v) : def; } catch(e){ return def; } }
    };
    
    let policies = DB.load('policies', []);
    let fatture  = DB.load('fatture', []);
    let currentPolicyId = null;
    let pendingType = null;
    let pendingTypeName = null;
    let currentFamilyMember = null;
    let pillar3Params = DB.load('pillar3Params', { capital: 0, annual: 7258, years: 25, rate: 2 });
    
    // ═══════════════════════════════════════════
    // NAVIGATION
    // ═══════════════════════════════════════════
    const screens = {};
    document.querySelectorAll('.screen').forEach(s => screens[s.id] = s);
    let currentScreen = 's-onboarding';
    
    function go(id) {
      if (!screens[id]) return;
      screens[currentScreen]?.classList.remove('active');
      screens[id].classList.add('active');
      currentScreen = id;
      // refresh data when entering key screens
      if (id === 's-home') renderHome();
      if (id === 's-stats') renderStats();
      if (id === 's-fatture') renderFatture();
      if (id === 's-scadenze') renderScadenze();
      if (id === 's-detail') renderDetail();
      if (id === 's-contatti') renderContatti();
      if (id === 's-famiglia') renderFamiglia();
      if (id === 's-famiglia-detail') renderFamigliaDetail();
      if (id === 's-calc3') openCalc3();
      window.scrollTo(0,0);
    }

    // ═══════════════════════════════════════════
    // ICONS map
    // ═══════════════════════════════════════════
    // ── CATEGORIE SPESE (fonte unica) ──
    const SVG = p => `<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2">${p}</svg>`;
    const CATS = {
      rent:      { name:'Affitto',             sub:'Casa, pigione',        color:'#3C3489', insurance:false, icon:SVG('<path d="m3 9 9-7 9 7v11a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2z"/><polyline points="9,22 9,12 15,12 15,22"/>') },
      health:    { name:'Cassa malati',        sub:'LAMal / LCA',          color:'#1A7A4A', insurance:true,  icon:SVG('<path d="M22 12h-4l-3 9L9 3l-3 9H2"/>') },
      rc:        { name:'Assicurazione',       sub:'RC, mobilia, auto...', color:'#1C5FD1', insurance:true,  icon:SVG('<path d="M12 22s8-4 8-10V5l-8-3-8 3v7c0 6 8 10 8 10z"/>') },
      leasing:   { name:'Leasing auto',        sub:'Rata veicolo',         color:'#0F6E56', insurance:false, icon:SVG('<path d="M5 11l1.5-4.2a2 2 0 0 1 1.9-1.3h7.2a2 2 0 0 1 1.9 1.3L19 11"/><path d="M5 11h14a1 1 0 0 1 1 1v4a1 1 0 0 1-1 1H5a1 1 0 0 1-1-1v-4a1 1 0 0 1 1-1z"/><circle cx="7.5" cy="14.5" r="1"/><circle cx="16.5" cy="14.5" r="1"/>') },
      pillar:    { name:'Terzo pilastro',      sub:'3a o 3b',              color:'#A05C10', insurance:true,  icon:SVG('<path d="M19 7V4a1 1 0 0 0-1-1H5a2 2 0 0 0 0 4h15a1 1 0 0 1 1 1v4h-3a2 2 0 0 0 0 4h3a1 1 0 0 0 1-1v-2a1 1 0 0 0-1-1"/>') },
      phone:     { name:'Telefono / Internet', sub:'Mobile, TV, web',      color:'#993C1D', insurance:false, icon:SVG('<rect x="7" y="2" width="10" height="20" rx="2"/><line x1="11" y1="18" x2="13" y2="18"/>') },
      transport: { name:'Trasporti',           sub:'Abbonamenti, FFS',     color:'#3B6D11', insurance:false, icon:SVG('<rect x="6" y="3" width="12" height="13" rx="2"/><path d="M6 11h12"/><path d="M8 20l-2 2"/><path d="M16 20l2 2"/>') },
      serafe:    { name:'SERAFE',              sub:'Canone radio-TV',      color:'#5F5E5A', insurance:false, icon:SVG('<rect x="2" y="7" width="20" height="13" rx="2"/><polyline points="8,3 12,7 16,3"/>') },
      tax:       { name:'Imposte',             sub:'Acconti, tasse',       color:'#993556', insurance:false, icon:SVG('<path d="M5 3v18l2-1 2 1 2-1 2 1 2-1 2 1V3l-2 1-2-1-2 1-2-1-2 1z"/><line x1="9" y1="9" x2="15" y2="9"/><line x1="9" y1="13" x2="15" y2="13"/>') },
      home:      { name:'Mobilia',             sub:'Casa, furto',          color:'#3C3489', insurance:true,  icon:SVG('<path d="m3 9 9-7 9 7v11a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2z"/>') },
      grey:      { name:'Altro',               sub:'Altre spese',          color:'#888',    insurance:false, icon:SVG('<circle cx="12" cy="12" r="10"/><line x1="12" y1="8" x2="12" y2="16"/><line x1="8" y1="12" x2="16" y2="12"/>') }
    };
    const GRID_ORDER = ['rent','health','rc','leasing','pillar','phone','transport','serafe','tax','grey'];
    const FREQ_LABEL = { mensile:'Mensile', trimestrale:'Trimestrale', annuale:'Annuale' };
    const TYPE_COLORS = Object.fromEntries(Object.entries(CATS).map(([k,v]) => [k, v.color]));
    const ICONS = Object.fromEntries(Object.entries(CATS).map(([k,v]) => [k, v.icon]));

    // Importo normalizzato a mensile in base alla frequenza
    function monthly(p) {
      const a = parseFloat(p.price) || 0;
      const f = p.freq || 'mensile';
      return f === 'annuale' ? a / 12 : f === 'trimestrale' ? a / 3 : a;
    }

    function renderCatGrid() {
      const g = document.getElementById('cat-grid');
      if (!g) return;
      g.innerHTML = GRID_ORDER.map(k => {
        const c = CATS[k];
        return `<div class="card-row" onclick="openAddForm('${c.name.replace(/'/g,"\\'")}','${k}')">
          <div class="row-icon ic-${k}">${c.icon}</div>
          <div class="row-main"><div class="row-title">${c.name}</div><div class="row-sub">${c.sub}</div></div>
          <div class="row-chevron"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><polyline points="9,18 15,12 9,6"/></svg></div>
        </div>`;
      }).join('');
    }

    // Compagnie assicurative svizzere conosciute (per il menu a tendina)
    const INSURERS = [
      "CSS","AXA","Zurich","La Mobiliare","Helsana","Swica",
      "Sanitas","KPT","Concordia","Visana","ÖKK","Sympany","Atupri",
      "Assura","Supra","Groupe Mutuel","EGK","Generali","Allianz",
      "Helvetia","Vaudoise","Baloise","TCS","CAP","DAS","Smile"
    ];
    const FAMILY_MEMBERS = ["Io","Coniuge/Partner","Figlio/a","Altro familiare"];
    document.addEventListener('DOMContentLoaded', () => {
      const dl = document.getElementById('insurer-list');
      if (dl) dl.innerHTML = INSURERS.map(i => `<option value="${i}">`).join('');
      const ml = document.getElementById('member-list');
      if (ml) ml.innerHTML = FAMILY_MEMBERS.map(m => `<option value="${m}">`).join('');
      renderCatGrid();
    });
    
    // ═══════════════════════════════════════════
    // HOME
    // ═══════════════════════════════════════════
    function renderHome() {
      const list = document.getElementById('policy-list');
      const empty = document.getElementById('home-empty');
      const summary = document.getElementById('home-summary');
      list.innerHTML = '';
    
      const subtitle = document.getElementById('home-subtitle');
      if (policies.length === 0) {
        empty.style.display = 'flex';
        summary.style.display = 'none';
        if (subtitle) subtitle.textContent = 'Nessuna spesa ancora';
        return;
      }
      empty.style.display = 'none';
      summary.style.display = 'block';
      if (subtitle) subtitle.textContent = policies.length + (policies.length === 1 ? ' spesa registrata' : ' spese registrate');
    
      const total = policies.reduce((s, p) => s + monthly(p), 0);
      document.getElementById('total-monthly').textContent = 'CHF ' + total.toFixed(0);

      const today = new Date();
      policies.forEach(p => {
        const days = p.renew ? Math.round((new Date(p.renew) - today) / 86400000) : null;
        const badgeHtml = days !== null && days < 60
          ? `<div class="badge b-amber">Scade tra ${days}gg</div>`
          : `<div class="badge b-green">${FREQ_LABEL[p.freq||'mensile']}</div>`;
        const row = document.createElement('div');
        row.className = 'card-row';
        row.style.cssText = 'background:var(--surface);border-radius:var(--r-sm);margin-bottom:8px;box-shadow:0 1px 3px rgba(0,0,0,0.05)';
        row.innerHTML = `
          <div class="row-icon ic-${p.type}">${ICONS[p.type]||ICONS.grey}</div>
          <div class="row-main">
            <div class="row-title">${escHtml(p.name)}</div>
            <div class="row-sub">${escHtml(p.company)}</div>
          </div>
          <div class="row-right">
            <div class="row-price">CHF ${monthly(p).toFixed(0)}/m</div>
            ${badgeHtml}
          </div>`;
        row.onclick = () => { currentPolicyId = p.id; go('s-detail'); };
        list.appendChild(row);
      });
    }
    
    // ═══════════════════════════════════════════
    // ADD POLIZZA
    // ═══════════════════════════════════════════
    function openAddForm(name, type) {
      pendingTypeName = name;
      pendingType = type;
      const ins = !!(CATS[type] && CATS[type].insurance);
      document.getElementById('form-title').textContent = name;
      document.getElementById('f-company').value = '';
      document.getElementById('f-price').value = '';
      document.getElementById('f-freq').value = 'mensile';
      document.getElementById('f-num').value = '';
      document.getElementById('f-renew').value = '';
      document.getElementById('f-member').value = '';
      document.getElementById('f-email').value = '';
      document.getElementById('f-phone').value = '';
      document.getElementById('f-notes').value = '';
      document.getElementById('f-company-label').textContent = ins ? 'Compagnia assicurativa' : 'Fornitore / nome';
      document.getElementById('f-num-wrap').style.display = ins ? 'block' : 'none';
      document.getElementById('f-renew-label').textContent = ins ? 'Data rinnovo' : 'Prossima scadenza (opzionale)';
      updateFreqHint();
      go('s-form-polizza');
    }

    function updateFreqHint() {
      const a = parseFloat(document.getElementById('f-price').value) || 0;
      const f = document.getElementById('f-freq').value;
      const hint = document.getElementById('f-freq-hint');
      if (a > 0 && f !== 'mensile') {
        const m = f === 'annuale' ? a / 12 : a / 3;
        hint.style.display = 'block';
        hint.innerHTML = 'Conteggiato come <b>CHF ' + m.toFixed(2) + '/mese</b> nel totale';
      } else {
        hint.style.display = 'none';
      }
    }

    function savePolizza() {
      const ins     = !!(CATS[pendingType] && CATS[pendingType].insurance);
      const company = document.getElementById('f-company').value.trim();
      const price   = document.getElementById('f-price').value;
      const freq    = document.getElementById('f-freq').value;
      const num     = document.getElementById('f-num').value.trim();
      const renew   = document.getElementById('f-renew').value;
      if (!company) { alert(ins ? 'Inserisci il nome della compagnia' : 'Inserisci il nome del fornitore'); return; }
      if (!price || parseFloat(price) <= 0) { alert('Inserisci l\\'importo'); return; }
      if (ins && !num) { alert('Inserisci il numero di polizza'); return; }
      if (ins && !renew) { alert('Inserisci la data di rinnovo'); return; }
      const p = {
        id: Date.now().toString(),
        name: pendingTypeName,
        type: pendingType,
        company,
        price: parseFloat(price) || 0,
        freq,
        num,
        renew,
        member: document.getElementById('f-member').value.trim(),
        email:  document.getElementById('f-email').value.trim(),
        phone:  document.getElementById('f-phone').value.trim(),
        notes:  document.getElementById('f-notes').value.trim(),
        docs: []
      };
      policies.push(p);
      DB.save('policies', policies);

      // keep the 3rd pillar calculator in sync with the premium
      if (p.type === 'pillar') {
        pillar3Params = { ...pillar3Params, annual: Math.round(monthly(p) * 12) };
        DB.save('pillar3Params', pillar3Params);
      }

      go('s-success');
    }
    
    // ═══════════════════════════════════════════
    // DETAIL
    // ═══════════════════════════════════════════
    function renderDetail() {
      const p = policies.find(x => x.id === currentPolicyId);
      if (!p) { go('s-home'); return; }
    
      document.getElementById('detail-header-slot').innerHTML = `
        <div class="detail-pill ic-${p.type}" style="border-radius:20px;padding:4px 12px">
          ${ICONS[p.type]||''} ${escHtml(p.name)}
        </div>
        <div class="detail-name">${escHtml(p.company)}</div>
        <div class="detail-company">${escHtml(p.name)}</div>`;
    
      const isIns = !!(CATS[p.type] && CATS[p.type].insurance);
      document.getElementById('detail-info').innerHTML = `
        <div class="info-row"><span class="info-label">Costo mensile</span><span class="info-val">CHF ${monthly(p).toFixed(2)}</span></div>
        ${(p.freq && p.freq !== 'mensile') ? `<div class="info-row"><span class="info-label">Importo (${FREQ_LABEL[p.freq]})</span><span class="info-val">CHF ${parseFloat(p.price||0).toFixed(2)}</span></div>` : ''}
        ${p.num ? `<div class="info-row"><span class="info-label">N° polizza</span><span class="info-val">${escHtml(p.num)}</span></div>` : ''}
        ${p.renew ? `<div class="info-row"><span class="info-label">${isIns ? 'Rinnovo' : 'Scadenza'}</span><span class="info-val">${formatDate(p.renew)}</span></div>` : ''}
        ${p.member ? `<div class="info-row"><span class="info-label">Membro famiglia</span><span class="info-val">${escHtml(p.member)}</span></div>` : ''}
        ${p.email ? `<div class="info-row"><span class="info-label">Email</span><span class="info-val">${escHtml(p.email)}</span></div>` : ''}
        ${p.phone ? `<div class="info-row"><span class="info-label">Telefono</span><span class="info-val">${escHtml(p.phone)}</span></div>` : ''}
        ${p.notes ? `<div class="info-row"><span class="info-label">Note</span><span class="info-val" style="font-size:12px;text-align:right;max-width:60%">${escHtml(p.notes)}</span></div>` : ''}`;

      const docsEl = document.getElementById('detail-docs');
      if (p.docs && p.docs.length > 0) {
        docsEl.innerHTML = p.docs.map(d => `
          <div class="doc-item">
            <div class="doc-icon"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><path d="M14 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V8z"/><polyline points="14,2 14,8 20,8"/></svg></div>
            <div><div class="doc-name">${escHtml(d.name)}</div><div class="doc-date">${d.date}</div></div>
          </div>`).join('');
      } else {
        docsEl.innerHTML = `<div class="info-row"><span class="info-label" style="font-style:italic">Nessun documento caricato</span></div>`;
      }

      // contact action buttons (call/email)
      const actions = document.getElementById('detail-contact-actions');
      let btns = '';
      if (p.phone) btns += `<a class="btn-ghost" style="display:block;text-decoration:none;text-align:center;box-sizing:border-box" href="tel:${escHtml(p.phone.replace(/\\s+/g,''))}">Chiama assistenza</a>`;
      if (p.email) btns += `<a class="btn-ghost" style="display:block;text-decoration:none;text-align:center;box-sizing:border-box" href="mailto:${escHtml(p.email)}">Scrivi una email</a>`;
      actions.innerHTML = btns;

      // disdetta letter shortcut for LAMal / cassa malati
      const disdettaEl = document.getElementById('detail-disdetta');
      if (p.type === 'health') {
        disdettaEl.innerHTML = `<button class="btn-ghost" onclick="openDisdetta()">Genera lettera di disdetta LAMal</button>`;
      } else {
        disdettaEl.innerHTML = '';
      }

      // growth chart for 3rd pillar policies, linked to the pillar 3 calculator
      const chartWrap = document.getElementById('detail-pillar-chart-wrap');
      if (p.type === 'pillar') {
        chartWrap.style.display = 'block';
        renderPillarChart();
      } else {
        chartWrap.style.display = 'none';
      }
    }

    function renderPillarChart() {
      const capital = pillar3Params.capital || 0;
      const annual  = pillar3Params.annual || 0;
      const rate    = (pillar3Params.rate || 0) / 100;
      const years   = pillar3Params.years > 0 ? pillar3Params.years : 20;

      const points = [{ year: 0, balance: capital }];
      let balance = capital;
      for (let y = 1; y <= years; y++) {
        balance = balance * (1 + rate) + annual;
        points.push({ year: y, balance });
      }
      const maxBal = Math.max(...points.map(pt => pt.balance), 1);

      const w = 300, h = 140, padL = 46, padR = 10, padT = 10, padB = 20;
      const plotW = w - padL - padR, plotH = h - padT - padB;
      const xStep = plotW / years;
      const coords = points.map((pt, i) => {
        const x = padL + i * xStep;
        const y2 = padT + plotH - (pt.balance / maxBal) * plotH;
        return [x, y2];
      });
      const linePath = 'M' + coords.map(c => `${c[0].toFixed(1)},${c[1].toFixed(1)}`).join(' L');
      const areaPath = linePath + ` L${(padL+plotW).toFixed(1)},${(padT+plotH).toFixed(1)} L${padL.toFixed(1)},${(padT+plotH).toFixed(1)} Z`;

      // horizontal gridlines (y axis, 4 bands) with CHF labels
      let hGrid = '';
      for (let i = 0; i <= 4; i++) {
        const gy = padT + plotH - (i / 4) * plotH;
        const val = Math.round(maxBal * i / 4);
        hGrid += `<line x1="${padL}" y1="${gy.toFixed(1)}" x2="${padL+plotW}" y2="${gy.toFixed(1)}" stroke="var(--border)" stroke-width="0.5"/>
          <text x="${(padL-4).toFixed(1)}" y="${(gy+3).toFixed(1)}" font-size="8" text-anchor="end" fill="var(--text-2)">${val.toLocaleString('it-CH')}</text>`;
      }

      // vertical gridlines (x axis, year ticks)
      const xTickStep = years <= 5 ? 1 : Math.ceil(years / 5);
      let vGrid = '';
      for (let y = 0; y <= years; y += xTickStep) {
        const gx = padL + y * xStep;
        vGrid += `<line x1="${gx.toFixed(1)}" y1="${padT}" x2="${gx.toFixed(1)}" y2="${padT+plotH}" stroke="var(--border)" stroke-width="0.5"/>
          <text x="${gx.toFixed(1)}" y="${h}" font-size="8" text-anchor="middle" fill="var(--text-2)">${y}</text>`;
      }
      // ensure final year label is shown
      if (years % xTickStep !== 0) {
        const gx = padL + plotW;
        vGrid += `<text x="${gx.toFixed(1)}" y="${h}" font-size="8" text-anchor="middle" fill="var(--text-2)">${years}</text>`;
      }

      const lastCoord = coords[coords.length - 1];
      const final = points[points.length - 1].balance;

      document.getElementById('detail-pillar-chart').innerHTML = `
        ${hGrid}
        ${vGrid}
        <line x1="${padL}" y1="${padT}" x2="${padL}" y2="${padT+plotH}" stroke="var(--border)" stroke-width="1"/>
        <line x1="${padL}" y1="${padT+plotH}" x2="${padL+plotW}" y2="${padT+plotH}" stroke="var(--border)" stroke-width="1"/>
        <path d="${areaPath}" fill="var(--amber-bg)"/>
        <path d="${linePath}" fill="none" stroke="var(--amber)" stroke-width="2"/>
        <circle cx="${lastCoord[0].toFixed(1)}" cy="${lastCoord[1].toFixed(1)}" r="2.5" fill="var(--amber)"/>
        <text x="${(lastCoord[0]-2).toFixed(1)}" y="${Math.max(lastCoord[1]-6, padT+8).toFixed(1)}" font-size="9" font-weight="600" text-anchor="end" fill="var(--amber-text)">CHF ${Math.round(final).toLocaleString('it-CH')}</text>`;

      document.getElementById('detail-pillar-info').textContent =
        `Stima dopo ${years} anni: CHF ${Math.round(final).toLocaleString('it-CH')} (versamento annuo CHF ${annual.toFixed(0)}, rendimento ${pillar3Params.rate || 0}%)`;
    }

    // ═══════════════════════════════════════════
    // LETTERA DI DISDETTA (LAMal)
    // ═══════════════════════════════════════════
    function openDisdetta() {
      const p = policies.find(x => x.id === currentPolicyId);
      if (!p) return;
      const today = new Date().toLocaleDateString('it-CH');
      const lines = [
        'Oggetto: Disdetta polizza assicurazione malattie di base (LAMal)',
        '',
        'Spett.le ' + p.company + ',',
        '',
        'con la presente comunico la disdetta della mia polizza di assicurazione malattie di base (LAMal)' + (p.num ? ', numero polizza ' + p.num : '') + ', con effetto al 31 dicembre dell\\'anno in corso, nei termini previsti dalla legge.',
        '',
        'Vi prego di confermarmi per iscritto la ricezione e l\\'avvenuta disdetta.',
        '',
        'Cordiali saluti',
        '',
        '[Nome e Cognome]',
        '[Indirizzo]',
        '[Data: ' + today + ']',
        '[Firma]'
      ];
      const text = lines.join('\\n');
      document.getElementById('disdetta-text').value = text;
      go('s-disdetta');
    }

    function sendDisdettaEmail() {
      const p = policies.find(x => x.id === currentPolicyId);
      const text = document.getElementById('disdetta-text').value;
      const subject = encodeURIComponent('Disdetta polizza LAMal');
      const body = encodeURIComponent(text);
      const to = p && p.email ? p.email : '';
      window.location.href = `mailto:${to}?subject=${subject}&body=${body}`;
    }

    function copyDisdettaText() {
      const ta = document.getElementById('disdetta-text');
      ta.select();
      try { document.execCommand('copy'); alert('Testo copiato negli appunti'); }
      catch(e) { alert('Seleziona e copia manualmente il testo'); }
    }
    
    function handleDocUpload(e) {
      const file = e.target.files[0];
      if (!file) return;
      const p = policies.find(x => x.id === currentPolicyId);
      if (!p) return;
      if (!p.docs) p.docs = [];
      p.docs.push({ name: file.name, date: new Date().toLocaleDateString('it-CH') });
      DB.save('policies', policies);
      renderDetail();
    }
    
    function deleteCurrentPolicy() {
      if (!confirm('Eliminare questa polizza?')) return;
      policies = policies.filter(p => p.id !== currentPolicyId);
      DB.save('policies', policies);
      go('s-home');
    }
    
    // ═══════════════════════════════════════════
    // FATTURE
    // ═══════════════════════════════════════════
    function saveFattura() {
      const company = document.getElementById('fat-company').value.trim();
      const amount  = document.getElementById('fat-amount').value;
      if (!company) { alert('Inserisci il nome della compagnia'); return; }
      const f = {
        id: Date.now().toString(),
        company,
        amount: parseFloat(amount) || 0,
        due: document.getElementById('fat-due').value,
        paid: false,
        date: new Date().toLocaleDateString('it-CH')
      };
      fatture.push(f);
      DB.save('fatture', fatture);
      go('s-success');
    }
    
    function handleFatturaUpload(e) {
      const file = e.target.files[0];
      if (!file) return;
      // Pre-fill company from filename (l'OCR la sovrascrive se trova di meglio)
      const name = file.name.replace(/\\.[^.]+$/, '').replace(/[-_]/g, ' ');
      document.getElementById('fat-company').value = name;
    }

    // ═══════════════════════════════════════════
    // OCR — riempimento automatico dei dati fattura
    // ═══════════════════════════════════════════
    // Chiamate dal lato Swift (Vision) durante la lettura di foto/PDF.
    window.showOCRSpinner = function() {
      // Mostra lo spinner solo se sei sulla schermata Nuova fattura
      if (document.getElementById('s-upload-fattura').classList.contains('active')) {
        document.getElementById('ocr-overlay').classList.add('show');
      }
    };
    window.hideOCRSpinner = function() {
      document.getElementById('ocr-overlay').classList.remove('show');
    };
    window.onOCRResult = function(res) {
      window.hideOCRSpinner();
      // Applica i dati solo nella form fattura, per non sporcare altri campi
      if (!document.getElementById('s-upload-fattura').classList.contains('active')) return;
      res = res || {};
      if (res.company) document.getElementById('fat-company').value = res.company;
      if (res.amount)  document.getElementById('fat-amount').value  = res.amount;
      if (res.date)    document.getElementById('fat-due').value     = res.date;
    };
    
    function renderFatture() {
      const daPagare = fatture.filter(f => !f.paid);
      const pagate   = fatture.filter(f => f.paid);
      const empty    = document.getElementById('fatture-empty');
      const secDP    = document.getElementById('fatture-da-pagare');
      const secP     = document.getElementById('fatture-pagate');
    
      if (fatture.length === 0) {
        empty.style.display = 'flex';
        secDP.style.display = 'none';
        secP.style.display = 'none';
        return;
      }
      empty.style.display = 'none';
    
      function renderList(items, elId, paid) {
        const el = document.getElementById(elId);
        el.innerHTML = items.map(f => `
          <div class="inv-item">
            <div class="inv-dot ${paid ? 'paid' : 'due'}"></div>
            <div>
              <div class="inv-name">${escHtml(f.company)}</div>
              <div class="inv-date">${paid ? 'Pagata' : 'Scade'} ${f.due ? formatDate(f.due) : f.date}</div>
            </div>
            <div class="inv-amount">CHF ${f.amount.toFixed(0)}</div>
            ${!paid ? `<button onclick="markPaid('${f.id}')" style="margin-left:8px;font-size:11px;padding:4px 8px;border:1px solid var(--green);color:var(--green);background:none;border-radius:6px;cursor:pointer;font-family:var(--font)">Pagata</button>` : ''}
          </div>`).join('');
      }
    
      if (daPagare.length > 0) {
        secDP.style.display = 'block';
        renderList(daPagare, 'list-da-pagare', false);
      } else { secDP.style.display = 'none'; }
    
      if (pagate.length > 0) {
        secP.style.display = 'block';
        renderList(pagate, 'list-pagate', true);
      } else { secP.style.display = 'none'; }
    }
    
    function markPaid(id) {
      const f = fatture.find(x => x.id === id);
      if (f) { f.paid = true; DB.save('fatture', fatture); renderFatture(); }
    }
    
    // ═══════════════════════════════════════════
    // STATS
    // ═══════════════════════════════════════════
    function renderStats() {
      const empty   = document.getElementById('stats-empty');
      const content = document.getElementById('stats-content');
      if (policies.length === 0) {
        empty.style.display = 'flex';
        content.style.display = 'none';
        return;
      }
      empty.style.display = 'none';
      content.style.display = 'block';
    
      const monthlyTot = policies.reduce((s, p) => s + monthly(p), 0);
      const annual  = monthlyTot * 12;
      document.getElementById('stats-annual').textContent  = 'CHF ' + Math.round(annual).toLocaleString('it-CH');
      document.getElementById('stats-monthly').textContent = 'CHF ' + monthlyTot.toFixed(0);
      document.getElementById('stats-count').textContent   = policies.length;
    
      const colors = TYPE_COLORS;

      const totalFat = fatture.reduce((s, f) => s + (f.amount||0), 0);
      const paidFat  = fatture.filter(f => f.paid).reduce((s, f) => s + (f.amount||0), 0);
      const dueFat   = totalFat - paidFat;
      document.getElementById('stats-fatture-total').textContent = 'CHF ' + totalFat.toFixed(0);
      document.getElementById('stats-fatture-detail').textContent =
        `${fatture.length} fatture · ${fatture.filter(f=>f.paid).length} pagate (CHF ${paidFat.toFixed(0)}) · ${fatture.filter(f=>!f.paid).length} da pagare`;
      document.getElementById('stats-versato').textContent  = 'CHF ' + paidFat.toFixed(0);
      document.getElementById('stats-dapagare').textContent = 'CHF ' + dueFat.toFixed(0);

      // ── interactive pie chart: premi mensili per tipo ──
      const byType = {};
      policies.forEach(p => { byType[p.type] = (byType[p.type]||0) + monthly(p); });
      const typeNames = Object.fromEntries(Object.entries(CATS).map(([k,v]) => [k, v.name]));
      const entries = Object.entries(byType).filter(([,v]) => v > 0);
      const totalAll = entries.reduce((s,[,v]) => s + v, 0);
      const pie = document.getElementById('stats-pie');
      const legend = document.getElementById('stats-pie-legend');
      if (totalAll === 0 || entries.length === 0) {
        pie.innerHTML = `<circle cx="50" cy="50" r="46" fill="none" stroke="var(--border)" stroke-width="10"/>`;
        legend.innerHTML = '';
      } else {
        let angle = -90; // start at top
        let slices = '';
        entries.forEach(([type, val]) => {
          const pct = val / totalAll;
          const dash = pct * 2 * Math.PI * 40;
          const circumference = 2 * Math.PI * 40;
          slices += `<circle cx="50" cy="50" r="40" fill="none" stroke="${colors[type]||'#888'}" stroke-width="18"
            stroke-dasharray="${dash} ${circumference - dash}" stroke-dashoffset="${-angle/360*circumference}"
            transform="rotate(-90 50 50)"/>`;
          angle += pct * 360;
        });
        pie.innerHTML = slices;
        legend.innerHTML = entries
          .sort(([,a],[,b]) => b - a)
          .map(([type,val]) => `
            <div style="display:flex;align-items:center;gap:10px;padding:7px 0;border-bottom:1px solid var(--border)">
              <span style="width:12px;height:12px;border-radius:50%;background:${colors[type]||'#888'};flex-shrink:0;display:inline-block"></span>
              <span style="flex:1;font-size:13px;min-width:0;overflow:hidden;text-overflow:ellipsis;white-space:nowrap">${escHtml(typeNames[type]||type)}</span>
              <span style="font-size:16px;font-weight:700;flex-shrink:0">${Math.round(val/totalAll*100)}%</span>
            </div>`).join('');
      }
    }

    // ═══════════════════════════════════════════
    // SPESE PER FAMILIARE
    // ═══════════════════════════════════════════
    function renderFamiglia() {
      const empty   = document.getElementById('famiglia-empty');
      const content = document.getElementById('famiglia-content');
      if (policies.length === 0) {
        empty.style.display = 'flex';
        content.style.display = 'none';
        return;
      }
      empty.style.display = 'none';
      content.style.display = 'block';

      const byMember = {};
      policies.forEach(p => {
        const m = p.member && p.member.trim() ? p.member.trim() : 'Non specificato';
        byMember[m] = (byMember[m]||0) + monthly(p);
      });
      const maxM = Math.max(...Object.values(byMember));
      document.getElementById('stats-family').innerHTML = Object.entries(byMember).map(([member, val]) => {
        const pct = maxM > 0 ? Math.round(val / maxM * 100) : 0;
        return `<div class="bar-row" style="cursor:pointer" onclick="openFamigliaDetail('${escHtml(member)}')">
          <div class="bar-label">${escHtml(member)}</div>
          <div class="bar-track"><div class="bar-fill" style="width:${pct}%;background:var(--blue)"></div></div>
          <div class="bar-val">CHF ${val.toFixed(0)}</div>
        </div>`;
      }).join('');
    }

    function openFamigliaDetail(member) {
      currentFamilyMember = member;
      go('s-famiglia-detail');
    }

    function renderFamigliaDetail() {
      const member = currentFamilyMember;
      if (!member) { go('s-famiglia'); return; }
      const memberPolicies = policies.filter(p => {
        const m = p.member && p.member.trim() ? p.member.trim() : 'Non specificato';
        return m === member;
      });
      if (memberPolicies.length === 0) { go('s-famiglia'); return; }

      document.getElementById('famiglia-detail-name').textContent = member;
      const total = memberPolicies.reduce((s, p) => s + monthly(p), 0);
      document.getElementById('famiglia-detail-total').textContent = 'CHF ' + total.toFixed(0);

      document.getElementById('famiglia-detail-list').innerHTML = memberPolicies.map(p => `
        <div class="card-row" style="background:var(--surface);border-radius:var(--r-sm);margin-bottom:8px;box-shadow:0 1px 3px rgba(0,0,0,0.05);cursor:pointer" onclick="currentPolicyId='${p.id}';go('s-detail')">
          <div class="row-icon ic-${p.type}">${ICONS[p.type]||ICONS.grey}</div>
          <div class="row-main">
            <div class="row-title">${escHtml(p.name)}</div>
            <div class="row-sub">${escHtml(p.company)}</div>
          </div>
          <div class="row-right">
            <div class="row-price">CHF ${monthly(p).toFixed(0)}/m</div>
          </div>
        </div>`).join('');
    }


    // ═══════════════════════════════════════════
    // SCADENZE
    // ═══════════════════════════════════════════
    function renderScadenze() {
      const withDates = policies.filter(p => p.renew);
      const empty = document.getElementById('scadenze-empty');
      const list  = document.getElementById('scadenze-list');
      if (withDates.length === 0) {
        empty.style.display = 'flex';
        list.style.display = 'none';
        return;
      }
      empty.style.display = 'none';
      list.style.display = 'block';
      const today = new Date();
      const sorted = [...withDates].sort((a,b) => new Date(a.renew) - new Date(b.renew));
      list.innerHTML = sorted.map(p => {
        const d = new Date(p.renew);
        const days = Math.round((d - today) / 86400000);
        const mon = d.toLocaleString('it-CH', {month:'short'}).toUpperCase();
        const isAlert = days < 60;
        return `<div class="scad-item">
          <div class="scad-date"><div class="scad-month">${mon}</div><div class="scad-day">${d.getDate()}</div></div>
          <div><div class="scad-name">${escHtml(p.name)} · ${escHtml(p.company)}</div><div class="scad-desc">${days > 0 ? `Tra ${days} giorni` : 'Scaduta'}</div></div>
          <div class="scad-dot ${isAlert ? 'alert' : 'neutral'}"></div>
        </div>`;
      }).join('');
    }
    
    // ═══════════════════════════════════════════
    // CONTATTI
    // ═══════════════════════════════════════════
    function renderContatti() {
      const withContact = policies.filter(p => p.email || p.phone);
      const empty = document.getElementById('contatti-empty');
      const list  = document.getElementById('contatti-list');
      if (withContact.length === 0) {
        empty.style.display = 'flex';
        list.innerHTML = '';
        return;
      }
      empty.style.display = 'none';
      list.innerHTML = withContact.map(p => `
        <div class="card-group">
          <div class="card-row" style="cursor:default">
            <div class="row-icon ic-${p.type}">${ICONS[p.type]||ICONS.grey}</div>
            <div class="row-main">
              <div class="row-title">${escHtml(p.company)}</div>
              <div class="row-sub">${escHtml(p.name)}</div>
            </div>
          </div>
          ${p.phone ? `<a class="card-row" style="text-decoration:none;color:var(--text)" href="tel:${escHtml(p.phone.replace(/\\s+/g,''))}"><div class="row-main"><div class="row-title">${escHtml(p.phone)}</div><div class="row-sub">Telefono</div></div></a>` : ''}
          ${p.email ? `<a class="card-row" style="text-decoration:none;color:var(--text)" href="mailto:${escHtml(p.email)}"><div class="row-main"><div class="row-title">${escHtml(p.email)}</div><div class="row-sub">Email</div></div></a>` : ''}
        </div>`).join('');
    }

    // ═══════════════════════════════════════════
    // CALCOLATORE 3° PILASTRO
    // ═══════════════════════════════════════════
    function openCalc3() {
      document.getElementById('c3-capital').value = pillar3Params.capital || '';
      document.getElementById('c3-annual').value  = pillar3Params.annual;
      document.getElementById('c3-years').value   = pillar3Params.years || '';
      document.getElementById('c3-rate').value    = pillar3Params.rate;
      if (pillar3Params.years > 0) calcPillar3();
    }

    function calcPillar3() {
      const capital = parseFloat(document.getElementById('c3-capital').value) || 0;
      const annual  = parseFloat(document.getElementById('c3-annual').value) || 0;
      const years   = parseInt(document.getElementById('c3-years').value) || 0;
      const ratePct = parseFloat(document.getElementById('c3-rate').value) || 0;
      const rate    = ratePct / 100;
      if (years <= 0) { alert('Inserisci il numero di anni fino al pensionamento'); return; }

      pillar3Params = { capital, annual, years, rate: ratePct };
      DB.save('pillar3Params', pillar3Params);

      // keep all 3rd pillar policy premiums in sync with the calculator
      let pillarPoliciesChanged = false;
      policies.forEach(p => {
        if (p.type === 'pillar') {
          const newPrice = annual / 12;
          if (p.price !== newPrice || p.freq !== 'mensile') { p.price = newPrice; p.freq = 'mensile'; pillarPoliciesChanged = true; }
        }
      });
      if (pillarPoliciesChanged) DB.save('policies', policies);

      let balance = capital;
      let versato = capital;
      const rows = [];
      for (let y = 1; y <= years; y++) {
        balance = balance * (1 + rate) + annual;
        versato += annual;
        if (y === years || y % 5 === 0 || y === 1) {
          rows.push({ year: y, balance, versato });
        }
      }
      const final = balance;
      document.getElementById('c3-final').textContent   = 'CHF ' + Math.round(final).toLocaleString('it-CH');
      document.getElementById('c3-versato').textContent = 'CHF ' + Math.round(versato).toLocaleString('it-CH');
      document.getElementById('c3-interessi').textContent = 'CHF ' + Math.round(final - versato).toLocaleString('it-CH');

      document.getElementById('c3-table').innerHTML = rows.map(r => `
        <div class="info-row">
          <span class="info-label">Dopo ${r.year} ${r.year===1?'anno':'anni'}</span>
          <span class="info-val">CHF ${Math.round(r.balance).toLocaleString('it-CH')}</span>
        </div>`).join('');

      document.getElementById('c3-result').style.display = 'block';
    }

    // ═══════════════════════════════════════════
    // UTILS
    // ═══════════════════════════════════════════
    function escHtml(s) {
      if (!s) return '';
      return String(s).replace(/&/g,'&amp;').replace(/</g,'&lt;').replace(/>/g,'&gt;').replace(/"/g,'&quot;');
    }
    function formatDate(s) {
      if (!s) return '';
      try { return new Date(s).toLocaleDateString('it-CH'); } catch(e){ return s; }
    }
    
    function resetAll() {
      if (!confirm('Cancellare tutti i dati? L\\'operazione è irreversibile.')) return;
      policies = []; fatture = [];
      DB.save('policies', []); DB.save('fatture', []);
      go('s-home');
    }
    
    // ═══════════════════════════════════════════
    // iOS INSTALL BANNER
    // ═══════════════════════════════════════════
    // App nativa: il banner di installazione PWA non serve mai e resta nascosto.
    
    // ═══════════════════════════════════════════
    // INIT
    // ═══════════════════════════════════════════
    // If user already has data, skip onboarding
    if (policies.length > 0 || fatture.length > 0) {
      go('s-home');
    }
    </script>
    </body>
    </html>
    
    """

    override func viewDidLoad() {
        super.viewDidLoad()
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.websiteDataStore = WKWebsiteDataStore.default()
        let prefs = WKWebpagePreferences()
        prefs.allowsContentJavaScript = true
        config.defaultWebpagePreferences = prefs
        webView = WKWebView(frame: view.bounds, configuration: config)
        webView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.scrollView.bounces = false
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        view.addSubview(webView)
        // Origine stabile: con baseURL nil il localStorage non persiste tra le sessioni.
        webView.loadHTMLString(html, baseURL: URL(string: "https://polizzeapp.local/"))
    }

    func sendOCRToJS(_ result: OCRResult) {
        let safeCompany = result.company.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        let safeText = String(result.fullText.prefix(300))
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: " ")
        let js = "if(window.onOCRResult){window.onOCRResult({company:\"\(safeCompany)\",amount:\"\(result.amount)\",date:\"\(result.date)\",text:\"\(safeText)\"});}"
        DispatchQueue.main.async { self.webView.evaluateJavaScript(js, completionHandler: nil) }
    }

    func webView(_ webView: WKWebView,
                 runOpenPanelWith parameters: WKOpenPanelParameters,
                 initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping ([URL]?) -> Void) {
        fileCompletion = completionHandler
        let alert = UIAlertController(title: "Carica documento", message: nil, preferredStyle: .actionSheet)
        alert.addAction(UIAlertAction(title: "Fotocamera", style: .default) { _ in
            guard UIImagePickerController.isSourceTypeAvailable(.camera) else { return }
            let cam = UIImagePickerController(); cam.sourceType = .camera; cam.delegate = self
            self.present(cam, animated: true)
        })
        alert.addAction(UIAlertAction(title: "Libreria foto", style: .default) { _ in
            let lib = UIImagePickerController(); lib.sourceType = .photoLibrary; lib.delegate = self
            self.present(lib, animated: true)
        })
        alert.addAction(UIAlertAction(title: "File / PDF", style: .default) { _ in
            let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.pdf,.image], asCopy: true)
            picker.delegate = self; self.present(picker, animated: true)
        })
        alert.addAction(UIAlertAction(title: "Annulla", style: .cancel) { _ in completionHandler(nil) })
        if let pop = alert.popoverPresentationController {
            pop.sourceView = view
            pop.sourceRect = CGRect(x: view.bounds.midX, y: view.bounds.midY, width: 0, height: 0)
            pop.permittedArrowDirections = []
        }
        present(alert, animated: true)
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard let url = urls.first else { fileCompletion?(nil); fileCompletion = nil; return }
        fileCompletion?([url]); fileCompletion = nil
        runOCR(on: url)
    }
    func documentPickerWasCancelled(_ c: UIDocumentPickerViewController) {
        fileCompletion?(nil); fileCompletion = nil
    }

    func imagePickerController(_ picker: UIImagePickerController,
                                didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey:Any]) {
        picker.dismiss(animated: true)
        var ocrURL: URL? = nil
        if let url = info[.imageURL] as? URL {
            fileCompletion?([url]); ocrURL = url
        } else if let img = info[.originalImage] as? UIImage, let data = img.jpegData(compressionQuality: 0.85) {
            let tmp = FileManager.default.temporaryDirectory
                .appendingPathComponent("scan_\(Int(Date().timeIntervalSince1970)).jpg")
            try? data.write(to: tmp); fileCompletion?([tmp]); ocrURL = tmp
        } else { fileCompletion?(nil) }
        fileCompletion = nil
        if let url = ocrURL { runOCR(on: url) }
    }
    func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
        picker.dismiss(animated: true); fileCompletion?(nil); fileCompletion = nil
    }

    func runOCR(on url: URL) {
        DispatchQueue.main.async {
            self.webView.evaluateJavaScript("if(window.showOCRSpinner)window.showOCRSpinner();", completionHandler: nil)
        }
        let ext = url.pathExtension.lowercased()
        if ext == "pdf" {
            OCREngine.extractText(from: url) { [weak self] r in self?.sendOCRToJS(r) }
        } else if let img = UIImage(contentsOfFile: url.path) {
            OCREngine.extractText(from: img) { [weak self] r in self?.sendOCRToJS(r) }
        } else {
            sendOCRToJS(OCRResult(fullText:"",company:"",amount:"",date:""))
        }
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        decisionHandler(.allow)
    }
}
