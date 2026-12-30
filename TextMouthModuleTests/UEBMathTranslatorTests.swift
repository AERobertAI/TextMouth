import XCTest
@testable import TextMouthParsers

/// Worked examples from ICEB's Unified English Braille technical standards:
/// - Guidelines for Technical Material (August 2014), with revised Section 1.7
///   (July 2025) and Section 3 (October 2018);
/// - Rules of Unified English Braille (Third Edition, 2024), Sections 3, 5, 6, and 11.
///
/// Recorded from the official ICEB PDF and BRF editions before writing the
/// translator. No example's braille is altered to make a test pass.
final class UEBMathTranslatorTests: XCTestCase {
    /// One worked example from the ICEB guidelines, with its source section,
    /// MathML, surrounding contraction mode, and the guide's exact braille.
    struct GuideExample {
        let section: String
        let label: String
        let mathML: String
        let contracted: Bool
        let braille: String
    }

    /// All 219 worked examples taken from ICEB's guidelines and rulebook.
    static let guideExamples: [GuideExample] = [
        GuideExample(section: "GTM 1.6", label: "V = IR", mathML: "<math><mi>V</mi><mo>=</mo><mi>I</mi><mi>R</mi></math>", contracted: true, braille: "⠰⠠⠧⠀⠐⠶⠀⠠⠠⠊⠗"),
        GuideExample(section: "GTM 1.6", label: "AB^2", mathML: "<math><msup><mrow><mi>A</mi><mi>B</mi></mrow><mn>2</mn></msup></math>", contracted: true, braille: "⠠⠠⠁⠃⠰⠔⠼⠃"),
        GuideExample(section: "GTM 1.6", label: "HHHh", mathML: "<math><mi>H</mi><mi>H</mi><mi>H</mi><mi>h</mi></math>", contracted: true, braille: "⠠⠓⠠⠓⠠⠓⠓"),
        GuideExample(section: "GTM 1.7.1", label: "3 - 2 1/2 =", mathML: "<math><mn>3</mn><mo>−</mo><mn>2</mn><mfrac><mn>1</mn><mn>2</mn></mfrac><mo>=</mo></math>", contracted: true, braille: "⠼⠉⠐⠤⠼⠃⠼⠁⠌⠃⠀⠐⠶"),
        GuideExample(section: "GTM 1.7.2", label: "y = x + 4c", mathML: "<math><mi>y</mi><mo>=</mo><mi>x</mi><mo>+</mo><mn>4</mn><mi>c</mi></math>", contracted: true, braille: "⠰⠽⠀⠐⠶⠀⠭⠐⠖⠼⠙⠰⠉"),
        GuideExample(section: "GTM 1.7.3", label: "x^2", mathML: "<math><msup><mi>x</mi><mn>2</mn></msup></math>", contracted: true, braille: "⠭⠰⠔⠼⠃"),
        GuideExample(section: "GTM 1.7.3", label: "x -> infinity", mathML: "<math><mi>x</mi><mo>→</mo><mo>∞</mo></math>", contracted: true, braille: "⠰⠭⠀⠰⠳⠕⠀⠼⠿"),
        GuideExample(section: "GTM 1.7.3", label: "x / y", mathML: "<math><mfrac><mi>x</mi><mi>y</mi></mfrac></math>", contracted: true, braille: "⠰⠰⠷⠭⠨⠌⠽⠾"),
        GuideExample(section: "GTM 1.7.3", label: "x_a = x_b = x_c", mathML: "<math><msub><mi>x</mi><mi>a</mi></msub><mo>=</mo><msub><mi>x</mi><mi>b</mi></msub><mo>=</mo><msub><mi>x</mi><mi>c</mi></msub></math>", contracted: true, braille: "⠰⠰⠰⠭⠢⠁⠀⠐⠶⠀⠭⠢⠃⠀⠐⠶⠀⠭⠢⠉⠰⠄"),
        GuideExample(section: "GTM 1.7.9", label: "y = x", mathML: "<math><mi>y</mi><mo>=</mo><mi>x</mi></math>", contracted: true, braille: "⠰⠽⠀⠐⠶⠀⠰⠭"),
        GuideExample(section: "GTM 1.7.9", label: "sqrt(25) = 5", mathML: "<math><msqrt><mn>25</mn></msqrt><mo>=</mo><mn>5</mn></math>", contracted: true, braille: "⠰⠩⠼⠃⠑⠬⠀⠐⠶⠀⠼⠑"),
        GuideExample(section: "GTM 1.7.9", label: "sqrt(x) = 7", mathML: "<math><msqrt><mi>x</mi></msqrt><mo>=</mo><mn>7</mn></math>", contracted: true, braille: "⠰⠰⠩⠭⠬⠀⠐⠶⠀⠼⠛"),
        GuideExample(section: "GTM 1.7.9", label: "ms^-1", mathML: "<math><mi>m</mi><msup><mi>s</mi><mrow><mo>−</mo><mn>1</mn></mrow></msup></math>", contracted: true, braille: "⠰⠰⠍⠎⠔⠣⠐⠤⠼⠁⠜"),
        GuideExample(section: "GTM 1.7.9", label: "y = x / 2", mathML: "<math><mi>y</mi><mo>=</mo><mfrac><mi>x</mi><mn>2</mn></mfrac></math>", contracted: true, braille: "⠰⠽⠀⠐⠶⠀⠰⠷⠭⠨⠌⠼⠃⠾"),
        GuideExample(section: "GTM 1.7.9", label: "y = x^2 / 2", mathML: "<math><mi>y</mi><mo>=</mo><mfrac><msup><mi>x</mi><mn>2</mn></msup><mn>2</mn></mfrac></math>", contracted: true, braille: "⠰⠽⠀⠐⠶⠀⠰⠰⠷⠭⠔⠼⠃⠨⠌⠼⠃⠾"),
        GuideExample(section: "GTM 1.7.9", label: "x/y = c/d", mathML: "<math><mfrac><mi>x</mi><mi>y</mi></mfrac><mo>=</mo><mfrac><mi>c</mi><mi>d</mi></mfrac></math>", contracted: true, braille: "⠰⠰⠷⠭⠨⠌⠽⠾⠀⠐⠶⠀⠰⠰⠷⠉⠨⠌⠙⠾"),
        GuideExample(section: "GTM 1.7.9", label: "(x, y)", mathML: "<math><mo>(</mo><mi>x</mi><mo>,</mo><mi>y</mi><mo>)</mo></math>", contracted: true, braille: "⠐⠣⠰⠭⠂⠀⠰⠽⠐⠜"),
        GuideExample(section: "GTM 1.7.9", label: "(x_i, y_i)", mathML: "<math><mo>(</mo><msub><mi>x</mi><mi>i</mi></msub><mo>,</mo><msub><mi>y</mi><mi>i</mi></msub><mo>)</mo></math>", contracted: true, braille: "⠐⠣⠭⠰⠢⠊⠂⠀⠽⠰⠢⠊⠐⠜"),
        GuideExample(section: "GTM 1.7.9", label: "(x_i^2, y_i^2)", mathML: "<math><mo>(</mo><msubsup><mi>x</mi><mi>i</mi><mn>2</mn></msubsup><mo>,</mo><msubsup><mi>y</mi><mi>i</mi><mn>2</mn></msubsup><mo>)</mo></math>", contracted: true, braille: "⠰⠰⠐⠣⠭⠢⠊⠔⠼⠃⠂⠀⠰⠰⠽⠢⠊⠔⠼⠃⠐⠜"),
        GuideExample(section: "GTM 1.7.9", label: "B bar", mathML: "<math><mover accent=\"true\"><mi>B</mi><mo>¯</mo></mover></math>", contracted: true, braille: "⠠⠃⠰⠱"),
        GuideExample(section: "GTM 1.7.9", label: "M overleftrightarrow", mathML: "<math><mover accent=\"true\"><mi>M</mi><mo>↔</mo></mover></math>", contracted: true, braille: "⠠⠍⠨⠔⠰⠳⠺⠗⠕"),
        GuideExample(section: "GTM 1.7.9", label: "AZ overleftrightarrow", mathML: "<math><mover accent=\"true\"><mrow><mi>A</mi><mi>Z</mi></mrow><mo>↔</mo></mover></math>", contracted: true, braille: "⠰⠰⠣⠠⠠⠁⠵⠜⠨⠔⠳⠺⠗⠕"),
        GuideExample(section: "GTM 1.7.9", label: "27_13 Al", mathML: "<math><mmultiscripts><mi>Al</mi><mprescripts/><mn>13</mn><mn>27</mn></mmultiscripts></math>", contracted: true, braille: "⠰⠢⠼⠁⠉⠔⠼⠃⠛⠠⠁⠇"),
        GuideExample(section: "GTM 1.7.9", label: "O^(2-)", mathML: "<math><msup><mi>O</mi><mrow><mn>2</mn><mo>−</mo></mrow></msup></math>", contracted: true, braille: "⠰⠰⠠⠕⠔⠣⠼⠃⠐⠤⠜"),
        GuideExample(section: "GTM 1.7.9", label: "2H2(g) + O2(g) -> 2H2O(l)", mathML: "<math><mn>2</mn><msub><mi>H</mi><mn>2</mn></msub><mo>(</mo><mi>g</mi><mo>)</mo><mo>+</mo><msub><mi>O</mi><mn>2</mn></msub><mo>(</mo><mi>g</mi><mo>)</mo><mo>→</mo><mn>2</mn><msub><mi>H</mi><mn>2</mn></msub><mi>O</mi><mo>(</mo><mi>l</mi><mo>)</mo></math>", contracted: true, braille: "⠼⠃⠠⠓⠢⠼⠃⠐⠣⠛⠐⠜⠐⠖⠠⠕⠢⠼⠃⠐⠣⠛⠐⠜⠀⠰⠳⠕⠀⠼⠃⠠⠓⠢⠼⠃⠠⠕⠐⠣⠇⠐⠜"),
        GuideExample(section: "GTM 1.7.9", label: "y = mx + c", mathML: "<math><mi>y</mi><mo>=</mo><mi>m</mi><mi>x</mi><mo>+</mo><mi>c</mi></math>", contracted: true, braille: "⠰⠽⠀⠐⠶⠀⠍⠭⠐⠖⠉"),
        GuideExample(section: "GTM 1.7.9", label: "A = pi r^2", mathML: "<math><mi>A</mi><mo>=</mo><mi>π</mi><msup><mi>r</mi><mn>2</mn></msup></math>", contracted: true, braille: "⠠⠁⠀⠐⠶⠀⠨⠏⠗⠰⠔⠼⠃"),
        GuideExample(section: "GTM 1.7.9", label: "E = mc^2", mathML: "<math><mi>E</mi><mo>=</mo><mi>m</mi><msup><mi>c</mi><mn>2</mn></msup></math>", contracted: true, braille: "⠰⠠⠑⠀⠐⠶⠀⠍⠉⠰⠔⠼⠃"),
        GuideExample(section: "GTM 1.7.9", label: "x^2 - 2x + 1 = (x - 1)^2", mathML: "<math><msup><mi>x</mi><mn>2</mn></msup><mo>−</mo><mn>2</mn><mi>x</mi><mo>+</mo><mn>1</mn><mo>=</mo><msup><mrow><mo>(</mo><mi>x</mi><mo>−</mo><mn>1</mn><mo>)</mo></mrow><mn>2</mn></msup></math>", contracted: true, braille: "⠭⠰⠔⠼⠃⠐⠤⠼⠃⠭⠐⠖⠼⠁⠀⠐⠶⠀⠐⠣⠭⠐⠤⠼⠁⠐⠜⠔⠼⠃"),
        GuideExample(section: "GTM 1.7.9", label: "x_n = 1 + (-1^n)/n", mathML: "<math><msub><mi>x</mi><mi>n</mi></msub><mo>=</mo><mn>1</mn><mo>+</mo><mfrac><mrow><mo>−</mo><msup><mn>1</mn><mi>n</mi></msup></mrow><mi>n</mi></mfrac></math>", contracted: true, braille: "⠭⠰⠢⠝⠀⠐⠶⠀⠼⠁⠐⠖⠷⠐⠤⠼⠁⠔⠝⠨⠌⠝⠾"),
        GuideExample(section: "GTM 1.7.9", label: "x_n = 2^n / n^2", mathML: "<math><msub><mi>x</mi><mi>n</mi></msub><mo>=</mo><mfrac><msup><mn>2</mn><mi>n</mi></msup><msup><mi>n</mi><mn>2</mn></msup></mfrac></math>", contracted: true, braille: "⠭⠰⠢⠝⠀⠐⠶⠀⠰⠷⠼⠃⠔⠝⠨⠌⠝⠔⠼⠃⠾"),
        GuideExample(section: "GTM 1.7.9", label: "quadratic formula", mathML: "<math><mi>x</mi><mo>=</mo><mfrac><mrow><mo>−</mo><mi>b</mi><mo>±</mo><msqrt><msup><mi>b</mi><mn>2</mn></msup><mo>−</mo><mn>4</mn><mi>a</mi><mi>c</mi></msqrt></mrow><mrow><mn>2</mn><mi>a</mi></mrow></mfrac></math>", contracted: true, braille: "⠰⠭⠀⠐⠶⠀⠰⠰⠷⠐⠤⠃⠸⠖⠩⠃⠔⠼⠃⠐⠤⠼⠙⠰⠁⠉⠬⠨⠌⠼⠃⠰⠁⠾"),
        GuideExample(section: "GTM 1.7.9", label: "x sqrt(sin theta)", mathML: "<math><mi>x</mi><msqrt><mi>sin</mi><mo>&#x2061;</mo><mi>θ</mi></msqrt></math>", contracted: true, braille: "⠰⠰⠭⠩⠎⠊⠝⠨⠹⠬"),
        GuideExample(section: "GTM 1.7.9", label: "W = Fs", mathML: "<math><mi>W</mi><mo>=</mo><mi>F</mi><mi>s</mi></math>", contracted: true, braille: "⠰⠠⠺⠀⠐⠶⠀⠠⠋⠎"),
        GuideExample(section: "GTM 1.7.9", label: "V = int pi y^2 dx", mathML: "<math><mi>V</mi><mo>=</mo><mo>∫</mo><mi>π</mi><msup><mi>y</mi><mn>2</mn></msup><mi>d</mi><mi>x</mi></math>", contracted: true, braille: "⠰⠠⠧⠀⠐⠶⠀⠰⠰⠮⠨⠏⠽⠔⠼⠃⠰⠙⠭"),
        GuideExample(section: "GTM 1.7.9", label: "g = 9.81 ms^-2", mathML: "<math><mi>g</mi><mo>=</mo><mn>9.81</mn><mspace/><mi>m</mi><msup><mi>s</mi><mrow><mo>−</mo><mn>2</mn></mrow></msup></math>", contracted: true, braille: "⠰⠛⠀⠐⠶⠀⠼⠊⠲⠓⠁⠀⠰⠰⠍⠎⠔⠣⠐⠤⠼⠃⠜"),
        GuideExample(section: "GTM 1.7.9", label: "v_1 = x ms^-1", mathML: "<math><msub><mi>v</mi><mn>1</mn></msub><mo>=</mo><mi>x</mi><mspace/><mi>m</mi><msup><mi>s</mi><mrow><mo>−</mo><mn>1</mn></mrow></msup></math>", contracted: true, braille: "⠰⠰⠰⠧⠢⠼⠁⠀⠐⠶⠀⠭⠀⠍⠎⠔⠣⠐⠤⠼⠁⠜⠰⠄"),
        GuideExample(section: "GTM 1.7.9", label: "P = {t, u, v}", mathML: "<math><mi>P</mi><mo>=</mo><mo>{</mo><mi>t</mi><mo>,</mo><mi>u</mi><mo>,</mo><mi>v</mi><mo>}</mo></math>", contracted: true, braille: "⠰⠰⠰⠠⠏⠀⠐⠶⠀⠸⠣⠞⠂⠀⠥⠂⠀⠧⠸⠜⠰⠄"),
        GuideExample(section: "GTM 1.7.9", label: "x_a = x_b = x_c = x_d", mathML: "<math><msub><mi>x</mi><mi>a</mi></msub><mo>=</mo><msub><mi>x</mi><mi>b</mi></msub><mo>=</mo><msub><mi>x</mi><mi>c</mi></msub><mo>=</mo><msub><mi>x</mi><mi>d</mi></msub></math>", contracted: true, braille: "⠰⠰⠰⠭⠢⠁⠀⠐⠶⠀⠭⠢⠃⠀⠐⠶⠀⠭⠢⠉⠀⠐⠶⠀⠭⠢⠙⠰⠄"),
        GuideExample(section: "GTM 1.7.9", label: "x^2 * x^3 = x^(2+3) = x^5", mathML: "<math><msup><mi>x</mi><mn>2</mn></msup><mo>×</mo><msup><mi>x</mi><mn>3</mn></msup><mo>=</mo><msup><mi>x</mi><mrow><mn>2</mn><mo>+</mo><mn>3</mn></mrow></msup><mo>=</mo><msup><mi>x</mi><mn>5</mn></msup></math>", contracted: true, braille: "⠰⠰⠰⠭⠔⠼⠃⠐⠦⠭⠔⠼⠉⠀⠐⠶⠀⠭⠔⠣⠼⠃⠐⠖⠼⠉⠜⠀⠐⠶⠀⠭⠔⠼⠑⠰⠄"),
        GuideExample(section: "GTM 1.7.9", label: "B -> C", mathML: "<math><mi>B</mi><mo>→</mo><mi>C</mi></math>", contracted: true, braille: "⠰⠰⠰⠠⠃⠀⠳⠕⠀⠠⠉⠰⠄"),
        GuideExample(section: "GTM 1.7.9", label: "x + y = 5", mathML: "<math><mi>x</mi><mo>+</mo><mi>y</mi><mo>=</mo><mn>5</mn></math>", contracted: true, braille: "⠭⠐⠖⠽⠀⠐⠶⠀⠼⠑"),
        GuideExample(section: "GTM 1.7.9", label: "CH4 + 4Cl2 -> CCl4 + 4HCl", mathML: "<math><mi>C</mi><msub><mi>H</mi><mn>4</mn></msub><mo>+</mo><mn>4</mn><msub><mi>Cl</mi><mn>2</mn></msub><mo>→</mo><mi>C</mi><msub><mi>Cl</mi><mn>4</mn></msub><mo>+</mo><mn>4</mn><mi>H</mi><mi>Cl</mi></math>", contracted: true, braille: "⠰⠰⠰⠠⠉⠠⠓⠢⠼⠙⠐⠖⠼⠙⠠⠉⠇⠢⠼⠃⠀⠳⠕⠀⠠⠉⠠⠉⠇⠢⠼⠙⠐⠖⠼⠙⠠⠓⠠⠉⠇⠰⠄"),
        GuideExample(section: "GTM 1.7.9", label: "14_6 C -> 14_7 N + 0_-1 beta", mathML: "<math><mmultiscripts><mi>C</mi><mprescripts/><mn>6</mn><mn>14</mn></mmultiscripts><mo>→</mo><mmultiscripts><mi>N</mi><mprescripts/><mn>7</mn><mn>14</mn></mmultiscripts><mo>+</mo><mmultiscripts><mi>β</mi><mprescripts/><mrow><mo>−</mo><mn>1</mn></mrow><mn>0</mn></mmultiscripts></math>", contracted: true, braille: "⠰⠰⠰⠢⠼⠋⠔⠼⠁⠙⠠⠉⠀⠳⠕⠀⠢⠼⠛⠔⠼⠁⠙⠠⠝⠐⠖⠢⠣⠐⠤⠼⠁⠜⠔⠼⠚⠨⠃⠰⠄"),
        GuideExample(section: "GTM 2.1", label: "456", mathML: "<math><mn>456</mn></math>", contracted: true, braille: "⠼⠙⠑⠋"),
        GuideExample(section: "GTM 2.1", label: "3,000", mathML: "<math><mn>3,000</mn></math>", contracted: true, braille: "⠼⠉⠂⠚⠚⠚"),
        GuideExample(section: "GTM 2.2", label: "8.93", mathML: "<math><mn>8.93</mn></math>", contracted: true, braille: "⠼⠓⠲⠊⠉"),
        GuideExample(section: "GTM 2.2", label: "0.7", mathML: "<math><mn>0.7</mn></math>", contracted: true, braille: "⠼⠚⠲⠛"),
        GuideExample(section: "GTM 2.2", label: ".7", mathML: "<math><mn>.7</mn></math>", contracted: true, braille: "⠼⠲⠛"),
        GuideExample(section: "GTM 2.10", label: "30c", mathML: "<math><mn>30</mn><mi>c</mi></math>", contracted: true, braille: "⠼⠉⠚⠰⠉"),
        GuideExample(section: "GTM 2.10", label: "30 cents sign", mathML: "<math><mn>30</mn><mo>¢</mo></math>", contracted: true, braille: "⠼⠉⠚⠈⠉"),
        GuideExample(section: "GTM 2.10", label: "$0.30", mathML: "<math><mo>$</mo><mn>0.30</mn></math>", contracted: true, braille: "⠈⠎⠼⠚⠲⠉⠚"),
        GuideExample(section: "GTM 2.10", label: "0 deg C", mathML: "<math><mn>0</mn><mo>°</mo><mi>C</mi></math>", contracted: true, braille: "⠼⠚⠘⠚⠠⠉"),
        GuideExample(section: "GTM 2.10", label: "32 deg F", mathML: "<math><mn>32</mn><mo>°</mo><mi>F</mi></math>", contracted: true, braille: "⠼⠉⠃⠘⠚⠠⠋"),
        GuideExample(section: "GTM 2.10", label: "15%", mathML: "<math><mn>15</mn><mo>%</mo></math>", contracted: true, braille: "⠼⠁⠑⠨⠴"),
        GuideExample(section: "GTM 2.10", label: "360 deg", mathML: "<math><mn>360</mn><mo>°</mo></math>", contracted: true, braille: "⠼⠉⠋⠚⠘⠚"),
        GuideExample(section: "GTM 2.10", label: "60 prime", mathML: "<math><mn>60</mn><mo>′</mo></math>", contracted: true, braille: "⠼⠋⠚⠶"),
        GuideExample(section: "GTM 2.10", label: "60 double prime", mathML: "<math><mn>60</mn><mo>″</mo></math>", contracted: true, braille: "⠼⠋⠚⠶⠶"),
        GuideExample(section: "GTM 2.10", label: "2 Omega", mathML: "<math><mn>2</mn><mspace/><mi>Ω</mi></math>", contracted: true, braille: "⠼⠃⠀⠠⠨⠺"),
        GuideExample(section: "RUEB 3.11.1", label: "33 deg 51' 35.9'' S", mathML: "<math><mn>33</mn><mo>°</mo><mn>51</mn><mo>′</mo><mn>35.9</mn><mo>″</mo><mi>S</mi></math>", contracted: true, braille: "⠼⠉⠉⠘⠚⠼⠑⠁⠶⠼⠉⠑⠲⠊⠶⠶⠠⠎"),
        GuideExample(section: "RUEB 3.15.1", label: "5'10''", mathML: "<math><mn>5</mn><mo>′</mo><mn>10</mn><mo>″</mo></math>", contracted: true, braille: "⠼⠑⠶⠼⠁⠚⠶⠶"),
        GuideExample(section: "RUEB 6.5.2", label: "3b", mathML: "<math><mn>3</mn><mi>b</mi></math>", contracted: true, braille: "⠼⠉⠰⠃"),
        GuideExample(section: "RUEB 6.5.2", label: "3B", mathML: "<math><mn>3</mn><mi>B</mi></math>", contracted: true, braille: "⠼⠉⠠⠃"),
        GuideExample(section: "RUEB 6.5.2", label: "3m", mathML: "<math><mn>3</mn><mi>m</mi></math>", contracted: true, braille: "⠼⠉⠍"),
        GuideExample(section: "RUEB 5.11.1", label: "3c uncontracted", mathML: "<math><mn>3</mn><mi>c</mi></math>", contracted: false, braille: "⠼⠉⠰⠉"),
        GuideExample(section: "RUEB 5.11.1", label: "x^2 uncontracted", mathML: "<math><msup><mi>x</mi><mn>2</mn></msup></math>", contracted: false, braille: "⠭⠔⠼⠃"),
        GuideExample(section: "RUEB 5.11.1", label: "x/y uncontracted", mathML: "<math><mfrac><mi>x</mi><mi>y</mi></mfrac></math>", contracted: false, braille: "⠷⠭⠨⠌⠽⠾"),
        GuideExample(section: "RUEB 5.11.1", label: "B -> C uncontracted", mathML: "<math><mi>B</mi><mo>→</mo><mi>C</mi></math>", contracted: false, braille: "⠠⠃⠀⠳⠕⠀⠠⠉"),
        GuideExample(section: "GTM 3.1.1", label: "2y = x + 4", mathML: "<math><mn>2</mn><mi>y</mi><mo>=</mo><mi>x</mi><mo>+</mo><mn>4</mn></math>", contracted: true, braille: "⠼⠃⠽⠀⠐⠶⠀⠭⠐⠖⠼⠙"),
        GuideExample(section: "GTM 3.1.1", label: "5 - 3 != 3 - 5", mathML: "<math><mn>5</mn><mo>−</mo><mn>3</mn><mo>≠</mo><mn>3</mn><mo>−</mo><mn>5</mn></math>", contracted: true, braille: "⠼⠑⠐⠤⠼⠉⠀⠐⠶⠈⠱⠀⠼⠉⠐⠤⠼⠑"),
        GuideExample(section: "GTM 3.1.1", label: "3 * 5 = 5 * 3 = 15", mathML: "<math><mn>3</mn><mo>×</mo><mn>5</mn><mo>=</mo><mn>5</mn><mo>×</mo><mn>3</mn><mo>=</mo><mn>15</mn></math>", contracted: true, braille: "⠼⠉⠐⠦⠼⠑⠀⠐⠶⠀⠼⠑⠐⠦⠼⠉⠀⠐⠶⠀⠼⠁⠑"),
        GuideExample(section: "GTM 3.1.1", label: "200g * 5 = 1kg", mathML: "<math><mn>200</mn><mi>g</mi><mo>×</mo><mn>5</mn><mo>=</mo><mn>1</mn><mi>k</mi><mi>g</mi></math>", contracted: true, braille: "⠼⠃⠚⠚⠰⠛⠐⠦⠼⠑⠀⠐⠶⠀⠼⠁⠅⠛"),
        GuideExample(section: "GTM 3.1.1", label: "3/15 = 3 div 15 = 0.2", mathML: "<math><mfrac><mn>3</mn><mn>15</mn></mfrac><mo>=</mo><mn>3</mn><mo>÷</mo><mn>15</mn><mo>=</mo><mn>0.2</mn></math>", contracted: true, braille: "⠼⠉⠌⠁⠑⠀⠐⠶⠀⠼⠉⠐⠌⠼⠁⠑⠀⠐⠶⠀⠼⠚⠲⠃"),
        GuideExample(section: "GTM 3.1.1", label: "15 +/- 0.5", mathML: "<math><mn>15</mn><mo>±</mo><mn>0.5</mn></math>", contracted: true, braille: "⠼⠁⠑⠸⠖⠼⠚⠲⠑"),
        GuideExample(section: "GTM 3.1.1", label: "x^2 - y^2 = (x +/- y)(x -/+ y)", mathML: "<math><msup><mi>x</mi><mn>2</mn></msup><mo>−</mo><msup><mi>y</mi><mn>2</mn></msup><mo>=</mo><mo>(</mo><mi>x</mi><mo>±</mo><mi>y</mi><mo>)</mo><mo>(</mo><mi>x</mi><mo>∓</mo><mi>y</mi><mo>)</mo></math>", contracted: true, braille: "⠭⠰⠔⠼⠃⠐⠤⠽⠔⠼⠃⠀⠐⠶⠀⠐⠣⠭⠸⠖⠽⠐⠜⠐⠣⠭⠸⠤⠽⠐⠜"),
        GuideExample(section: "GTM 3.1.1", label: "2 : 4 = 6 : 12", mathML: "<math><mn>2</mn><mo>:</mo><mn>4</mn><mo>=</mo><mn>6</mn><mo>:</mo><mn>12</mn></math>", contracted: true, braille: "⠼⠃⠒⠼⠙⠀⠐⠶⠀⠼⠋⠒⠼⠁⠃"),
        GuideExample(section: "GTM 3.1.1", label: "x : y", mathML: "<math><mi>x</mi><mo>:</mo><mi>y</mi></math>", contracted: true, braille: "⠭⠰⠒⠽"),
        GuideExample(section: "GTM 3.1.1", label: "1 : 2 :: x : 6", mathML: "<math><mn>1</mn><mo>:</mo><mn>2</mn><mo>∷</mo><mi>x</mi><mo>:</mo><mn>6</mn></math>", contracted: true, braille: "⠼⠁⠒⠼⠃⠀⠒⠒⠀⠭⠒⠼⠋"),
        GuideExample(section: "GTM 3.1.1", label: "3 * 1 < 3 + 1", mathML: "<math><mn>3</mn><mo>×</mo><mn>1</mn><mo>&lt;</mo><mn>3</mn><mo>+</mo><mn>1</mn></math>", contracted: true, braille: "⠼⠉⠐⠦⠼⠁⠀⠈⠣⠀⠼⠉⠐⠖⠼⠁"),
        GuideExample(section: "GTM 3.1.1", label: "4^2 > 4 + 4", mathML: "<math><msup><mn>4</mn><mn>2</mn></msup><mo>&gt;</mo><mn>4</mn><mo>+</mo><mn>4</mn></math>", contracted: true, braille: "⠼⠙⠔⠼⠃⠀⠈⠜⠀⠼⠙⠐⠖⠼⠙"),
        GuideExample(section: "GTM 3.1.1", label: "0 <= theta <= pi", mathML: "<math><mn>0</mn><mo>≤</mo><mi>θ</mi><mo>≤</mo><mi>π</mi></math>", contracted: true, braille: "⠼⠚⠀⠸⠈⠣⠀⠨⠹⠀⠸⠈⠣⠀⠨⠏"),
        GuideExample(section: "GTM 3.1.1", label: "a <= b", mathML: "<math><mi>a</mi><mo>≤</mo><mi>b</mi></math>", contracted: true, braille: "⠁⠀⠸⠈⠣⠀⠰⠃"),
        GuideExample(section: "GTM 3.1.1", label: "-a >= -b", mathML: "<math><mo>−</mo><mi>a</mi><mo>≥</mo><mo>−</mo><mi>b</mi></math>", contracted: true, braille: "⠐⠤⠁⠀⠸⠈⠜⠀⠐⠤⠃"),
        GuideExample(section: "GTM 3.1.1", label: "1 << 1000000", mathML: "<math><mn>1</mn><mo>≪</mo><mn>1000000</mn></math>", contracted: true, braille: "⠼⠁⠀⠨⠈⠣⠀⠼⠁⠚⠚⠚⠚⠚⠚"),
        GuideExample(section: "GTM 3.1.1", label: "1 >> 0.0000001", mathML: "<math><mn>1</mn><mo>≫</mo><mn>0.0000001</mn></math>", contracted: true, braille: "⠼⠁⠀⠨⠈⠜⠀⠼⠚⠲⠚⠚⠚⠚⠚⠚⠁"),
        GuideExample(section: "GTM 3.1.1", label: "1 equiv 5 (mod 4)", mathML: "<math><mn>1</mn><mo>≡</mo><mn>5</mn><mo>(</mo><mi>mod</mi><mspace/><mn>4</mn><mo>)</mo></math>", contracted: true, braille: "⠼⠁⠀⠸⠿⠀⠼⠑⠐⠣⠍⠕⠙⠀⠼⠙⠐⠜"),
        GuideExample(section: "GTM 3.1.1", label: "ABCD ||| EFGH", mathML: "<math><mi>A</mi><mi>B</mi><mi>C</mi><mi>D</mi><mo>⦀</mo><mi>E</mi><mi>F</mi><mi>G</mi><mi>H</mi></math>", contracted: true, braille: "⠠⠠⠁⠃⠉⠙⠀⠼⠸⠇⠀⠠⠠⠑⠋⠛⠓"),
        GuideExample(section: "GTM 3.1.1", label: "x ~ y", mathML: "<math><mi>x</mi><mo>∼</mo><mi>y</mi></math>", contracted: true, braille: "⠰⠭⠀⠈⠔⠀⠰⠽"),
        GuideExample(section: "GTM 3.1.1", label: "3.9 * 4.1 simeq 16", mathML: "<math><mn>3.9</mn><mo>×</mo><mn>4.1</mn><mo>≃</mo><mn>16</mn></math>", contracted: true, braille: "⠼⠉⠲⠊⠐⠦⠼⠙⠲⠁⠀⠸⠔⠀⠼⠁⠋"),
        GuideExample(section: "GTM 3.1.1", label: "15 deg C approx -9 deg F", mathML: "<math><mn>15</mn><mo>°</mo><mi>C</mi><mo>≈</mo><mo>−</mo><mn>9</mn><mo>°</mo><mi>F</mi></math>", contracted: true, braille: "⠼⠁⠑⠘⠚⠠⠉⠀⠘⠔⠀⠐⠤⠼⠊⠘⠚⠠⠋"),
        GuideExample(section: "GTM 3.1.1", label: "ABC cong XYZ", mathML: "<math><mi>A</mi><mi>B</mi><mi>C</mi><mo>≅</mo><mi>X</mi><mi>Y</mi><mi>Z</mi></math>", contracted: true, braille: "⠠⠠⠁⠃⠉⠀⠐⠸⠔⠀⠠⠠⠭⠽⠵"),
        GuideExample(section: "GTM 3.1.1", label: "pi doteqdot 3.142", mathML: "<math><mi>π</mi><mo>≑</mo><mn>3.142</mn></math>", contracted: true, braille: "⠨⠏⠀⠨⠐⠶⠀⠼⠉⠲⠁⠙⠃"),
        GuideExample(section: "GTM 3.1.1", label: "46 * 32 bumpeq 50 * 30", mathML: "<math><mn>46</mn><mo>×</mo><mn>32</mn><mo>≏</mo><mn>50</mn><mo>×</mo><mn>30</mn></math>", contracted: true, braille: "⠼⠙⠋⠐⠦⠼⠉⠃⠀⠘⠐⠶⠀⠼⠑⠚⠐⠦⠼⠉⠚"),
        GuideExample(section: "GTM 3.1.1", label: "2/3 bumpeq 0.67", mathML: "<math><mfrac><mn>2</mn><mn>3</mn></mfrac><mo>≏</mo><mn>0.67</mn></math>", contracted: true, braille: "⠼⠃⠌⠉⠀⠘⠐⠶⠀⠼⠚⠲⠋⠛"),
        GuideExample(section: "GTM 3.1.1", label: "v_1 bumpeq 0", mathML: "<math><msub><mi>v</mi><mn>1</mn></msub><mo>≏</mo><mn>0</mn></math>", contracted: true, braille: "⠧⠰⠢⠼⠁⠀⠘⠐⠶⠀⠼⠚"),
        GuideExample(section: "GTM 3.1.1", label: "y propto x", mathML: "<math><mi>y</mi><mo>∝</mo><mi>x</mi></math>", contracted: true, braille: "⠰⠽⠀⠸⠐⠶⠀⠰⠭"),
        GuideExample(section: "GTM 3.1.1", label: "PQ parallel KL", mathML: "<math><mi>P</mi><mi>Q</mi><mo>∥</mo><mi>K</mi><mi>L</mi></math>", contracted: true, braille: "⠠⠠⠏⠟⠀⠼⠇⠀⠠⠠⠅⠇"),
        GuideExample(section: "GTM 3.1.1", label: "PQ perp XY", mathML: "<math><mi>P</mi><mi>Q</mi><mo>⊥</mo><mi>X</mi><mi>Y</mi></math>", contracted: true, braille: "⠠⠠⠏⠟⠀⠼⠤⠀⠠⠠⠭⠽"),
        GuideExample(section: "GTM 3.1.3", label: "sum_{n=1}^{10} 3n", mathML: "<math><munderover><mo>∑</mo><mrow><mi>n</mi><mo>=</mo><mn>1</mn></mrow><mn>10</mn></munderover><mn>3</mn><mi>n</mi></math>", contracted: true, braille: "⠠⠨⠎⠨⠢⠰⠣⠝⠐⠶⠼⠁⠜⠨⠔⠼⠁⠚⠼⠉⠝"),
        GuideExample(section: "GTM 3.1.3", label: "int_{x=1}^{x=5} x^2 dx", mathML: "<math><msubsup><mo>∫</mo><mrow><mi>x</mi><mo>=</mo><mn>1</mn></mrow><mrow><mi>x</mi><mo>=</mo><mn>5</mn></mrow></msubsup><msup><mi>x</mi><mn>2</mn></msup><mi>d</mi><mi>x</mi></math>", contracted: true, braille: "⠰⠰⠮⠢⠣⠭⠐⠶⠼⠁⠜⠔⠣⠭⠐⠶⠼⠑⠜⠭⠔⠼⠃⠰⠙⠭"),
        GuideExample(section: "GTM 3.1.5", label: "2 ft + 4 ft = 6 ft", mathML: "<math><mn>2</mn><mspace/><mtext>ft</mtext><mo>+</mo><mn>4</mn><mspace/><mtext>ft</mtext><mo>=</mo><mn>6</mn><mspace/><mtext>ft</mtext></math>", contracted: true, braille: "⠼⠃⠀⠋⠞⠀⠐⠖⠀⠼⠙⠀⠋⠞⠀⠐⠶⠀⠼⠋⠀⠋⠞"),
        GuideExample(section: "GTM 3.1.5", label: "57.2 mm div 10 = .572 cm", mathML: "<math><mn>57.2</mn><mspace/><mtext>mm</mtext><mo>÷</mo><mn>10</mn><mo>=</mo><mn>.572</mn><mspace/><mtext>cm</mtext></math>", contracted: true, braille: "⠼⠑⠛⠲⠃⠀⠍⠍⠀⠐⠌⠀⠼⠁⠚⠀⠐⠶⠀⠼⠲⠑⠛⠃⠀⠉⠍"),
        GuideExample(section: "GTM 3.2", label: "2y = 2c - 4", mathML: "<math><mn>2</mn><mi>y</mi><mo>=</mo><mn>2</mn><mi>c</mi><mo>−</mo><mn>4</mn></math>", contracted: true, braille: "⠼⠃⠽⠀⠐⠶⠀⠼⠃⠰⠉⠐⠤⠼⠙"),
        GuideExample(section: "GTM 3.2", label: "d + ab = ac", mathML: "<math><mi>d</mi><mo>+</mo><mi>a</mi><mi>b</mi><mo>=</mo><mi>a</mi><mi>c</mi></math>", contracted: true, braille: "⠙⠐⠖⠁⠃⠀⠐⠶⠀⠰⠁⠉"),
        GuideExample(section: "GTM 3.4.1", label: "(f + g) o h = f o h + g o h", mathML: "<math><mo>(</mo><mi>f</mi><mo>+</mo><mi>g</mi><mo>)</mo><mo>∘</mo><mi>h</mi><mo>=</mo><mi>f</mi><mo>∘</mo><mi>h</mi><mo>+</mo><mi>g</mi><mo>∘</mo><mi>h</mi></math>", contracted: true, braille: "⠐⠣⠋⠐⠖⠛⠐⠜⠐⠴⠓⠀⠐⠶⠀⠋⠐⠴⠓⠐⠖⠛⠐⠴⠓"),
        GuideExample(section: "GTM 3.4.1", label: "(f o g)(x) = f(g(x))", mathML: "<math><mo>(</mo><mi>f</mi><mo>∘</mo><mi>g</mi><mo>)</mo><mo>(</mo><mi>x</mi><mo>)</mo><mo>=</mo><mi>f</mi><mo>(</mo><mi>g</mi><mo>(</mo><mi>x</mi><mo>)</mo><mo>)</mo></math>", contracted: true, braille: "⠐⠣⠋⠐⠴⠛⠐⠜⠐⠣⠭⠐⠜⠀⠐⠶⠀⠋⠐⠣⠛⠐⠣⠭⠐⠜⠐⠜"),
        GuideExample(section: "GTM 3.5.1", label: "3 * 2 = 2 * 3", mathML: "<math><mn>3</mn><mo>∗</mo><mn>2</mn><mo>=</mo><mn>2</mn><mo>∗</mo><mn>3</mn></math>", contracted: true, braille: "⠼⠉⠐⠔⠼⠃⠀⠐⠶⠀⠼⠃⠐⠔⠼⠉"),
        GuideExample(section: "GTM 3.5.1", label: "a * (b o c) = (a * b) o (a * c)", mathML: "<math><mi>a</mi><mo>∗</mo><mo>(</mo><mi>b</mi><mo>∘</mo><mi>c</mi><mo>)</mo><mo>=</mo><mo>(</mo><mi>a</mi><mo>∗</mo><mi>b</mi><mo>)</mo><mo>∘</mo><mo>(</mo><mi>a</mi><mo>∗</mo><mi>c</mi><mo>)</mo></math>", contracted: true, braille: "⠁⠐⠔⠐⠣⠃⠐⠴⠉⠐⠜⠀⠐⠶⠀⠐⠣⠁⠐⠔⠃⠐⠜⠐⠴⠐⠣⠁⠐⠔⠉⠐⠜"),
        GuideExample(section: "GTM 3.6", label: "3 + 7 = ?", mathML: "<math><mn>3</mn><mo>+</mo><mn>7</mn><mo>=</mo><mo>?</mo></math>", contracted: true, braille: "⠼⠉⠐⠖⠼⠛⠀⠐⠶⠀⠰⠦"),
        GuideExample(section: "GTM 5", label: "[2(x + y)] div 4 < 10", mathML: "<math><mo>[</mo><mn>2</mn><mo>(</mo><mi>x</mi><mo>+</mo><mi>y</mi><mo>)</mo><mo>]</mo><mo>÷</mo><mn>4</mn><mo>&lt;</mo><mn>10</mn></math>", contracted: true, braille: "⠨⠣⠼⠃⠐⠣⠭⠐⠖⠽⠐⠜⠨⠜⠐⠌⠼⠙⠀⠈⠣⠀⠼⠁⠚"),
        GuideExample(section: "GTM 5", label: "|-6| = |6| = 6", mathML: "<math><mo>|</mo><mo>−</mo><mn>6</mn><mo>|</mo><mo>=</mo><mo>|</mo><mn>6</mn><mo>|</mo><mo>=</mo><mn>6</mn></math>", contracted: true, braille: "⠸⠳⠐⠤⠼⠋⠸⠳⠀⠐⠶⠀⠸⠳⠼⠋⠸⠳⠀⠐⠶⠀⠼⠋"),
        GuideExample(section: "GTM 5", label: "<T_n>", mathML: "<math><mo>⟨</mo><msub><mi>T</mi><mi>n</mi></msub><mo>⟩</mo></math>", contracted: true, braille: "⠈⠣⠠⠞⠰⠢⠝⠈⠜"),
        GuideExample(section: "GTM 5", label: "A(3, -5)", mathML: "<math><mi>A</mi><mo>(</mo><mn>3</mn><mo>,</mo><mo>−</mo><mn>5</mn><mo>)</mo></math>", contracted: true, braille: "⠠⠁⠐⠣⠼⠉⠂⠀⠐⠤⠼⠑⠐⠜"),
        GuideExample(section: "GTM 6.1", label: "5/8", mathML: "<math><mfrac><mn>5</mn><mn>8</mn></mfrac></math>", contracted: true, braille: "⠼⠑⠌⠓"),
        GuideExample(section: "GTM 6.1", label: "5.7 / 2,000", mathML: "<math><mfrac><mn>5.7</mn><mn>2,000</mn></mfrac></math>", contracted: true, braille: "⠼⠑⠲⠛⠌⠃⠂⠚⠚⠚"),
        GuideExample(section: "GTM 6.2", label: "2 1/2", mathML: "<math><mn>2</mn><mfrac><mn>1</mn><mn>2</mn></mfrac></math>", contracted: true, braille: "⠼⠃⠼⠁⠌⠃"),
        GuideExample(section: "GTM 6.2", label: "1750 cm = 1 3/4 m", mathML: "<math><mn>1750</mn><mspace/><mtext>cm</mtext><mo>=</mo><mn>1</mn><mfrac><mn>3</mn><mn>4</mn></mfrac><mspace/><mtext>m</mtext></math>", contracted: true, braille: "⠼⠁⠛⠑⠚⠀⠉⠍⠀⠐⠶⠀⠼⠁⠼⠉⠌⠙⠀⠰⠍"),
        GuideExample(section: "GTM 6.3", label: "3/8 linear", mathML: "<math><mn>3</mn><mo>/</mo><mn>8</mn></math>", contracted: true, braille: "⠼⠉⠸⠌⠼⠓"),
        GuideExample(section: "GTM 6.4", label: "(2 1/2) / (x + y)", mathML: "<math><mfrac><mrow><mn>2</mn><mfrac><mn>1</mn><mn>2</mn></mfrac></mrow><mrow><mi>x</mi><mo>+</mo><mi>y</mi></mrow></mfrac></math>", contracted: true, braille: "⠰⠷⠼⠃⠼⠁⠌⠃⠨⠌⠭⠐⠖⠽⠾"),
        GuideExample(section: "GTM 6.4", label: "(2/3) / 5 linear in num", mathML: "<math><mfrac><mrow><mn>2</mn><mo>/</mo><mn>3</mn></mrow><mn>5</mn></mfrac></math>", contracted: true, braille: "⠰⠷⠼⠃⠸⠌⠼⠉⠨⠌⠼⠑⠾"),
        GuideExample(section: "GTM 6.4", label: "(x/2 + y/3) / (x + y)", mathML: "<math><mfrac><mrow><mfrac><mi>x</mi><mn>2</mn></mfrac><mo>+</mo><mfrac><mi>y</mi><mn>3</mn></mfrac></mrow><mrow><mi>x</mi><mo>+</mo><mi>y</mi></mrow></mfrac></math>", contracted: true, braille: "⠰⠰⠷⠷⠭⠨⠌⠼⠃⠾⠐⠖⠷⠽⠨⠌⠼⠉⠾⠨⠌⠭⠐⠖⠽⠾"),
        GuideExample(section: "GTM 6.5", label: "3/4", mathML: "<math><mfrac><mn>3</mn><mn>4</mn></mfrac></math>", contracted: true, braille: "⠼⠉⠌⠙"),
        GuideExample(section: "GTM 6.5", label: "73/4", mathML: "<math><mfrac><mn>73</mn><mn>4</mn></mfrac></math>", contracted: true, braille: "⠼⠛⠉⠌⠙"),
        GuideExample(section: "GTM 6.5", label: "3 / 4.2", mathML: "<math><mfrac><mn>3</mn><mn>4.2</mn></mfrac></math>", contracted: true, braille: "⠼⠉⠌⠙⠲⠃"),
        GuideExample(section: "GTM 6.5", label: "5 3/4", mathML: "<math><mn>5</mn><mfrac><mn>3</mn><mn>4</mn></mfrac></math>", contracted: true, braille: "⠼⠑⠼⠉⠌⠙"),
        GuideExample(section: "GTM 6.5", label: "x/4", mathML: "<math><mfrac><mi>x</mi><mn>4</mn></mfrac></math>", contracted: true, braille: "⠰⠷⠭⠨⠌⠼⠙⠾"),
        GuideExample(section: "GTM 6.5", label: "3/b", mathML: "<math><mfrac><mn>3</mn><mi>b</mi></mfrac></math>", contracted: true, braille: "⠰⠷⠼⠉⠨⠌⠃⠾"),
        GuideExample(section: "GTM 6.5", label: "a / (b + c)", mathML: "<math><mfrac><mi>a</mi><mrow><mi>b</mi><mo>+</mo><mi>c</mi></mrow></mfrac></math>", contracted: true, braille: "⠰⠰⠷⠁⠨⠌⠃⠐⠖⠉⠾"),
        GuideExample(section: "GTM 6.5", label: "3x / 4", mathML: "<math><mfrac><mrow><mn>3</mn><mi>x</mi></mrow><mn>4</mn></mfrac></math>", contracted: true, braille: "⠰⠷⠼⠉⠭⠨⠌⠼⠙⠾"),
        GuideExample(section: "GTM 6.5", label: "3^2 / 6", mathML: "<math><mfrac><msup><mn>3</mn><mn>2</mn></msup><mn>6</mn></mfrac></math>", contracted: true, braille: "⠰⠷⠼⠉⠔⠼⠃⠨⠌⠼⠋⠾"),
        GuideExample(section: "GTM 6.5", label: "$55 / 5", mathML: "<math><mfrac><mrow><mo>$</mo><mn>55</mn></mrow><mn>5</mn></mfrac></math>", contracted: true, braille: "⠰⠷⠈⠎⠼⠑⠑⠨⠌⠼⠑⠾"),
        GuideExample(section: "GTM 6.5", label: "24m / 3cm", mathML: "<math><mfrac><mrow><mn>24</mn><mi>m</mi></mrow><mrow><mn>3</mn><mi>c</mi><mi>m</mi></mrow></mfrac></math>", contracted: true, braille: "⠰⠷⠼⠃⠙⠍⠨⠌⠼⠉⠰⠉⠍⠾"),
        GuideExample(section: "GTM 6.5", label: "(2/3) / 4", mathML: "<math><mfrac><mfrac><mn>2</mn><mn>3</mn></mfrac><mn>4</mn></mfrac></math>", contracted: true, braille: "⠰⠷⠼⠃⠌⠉⠨⠌⠼⠙⠾"),
        GuideExample(section: "GTM 6.5", label: "(2 - 5) / 3", mathML: "<math><mfrac><mrow><mn>2</mn><mo>−</mo><mn>5</mn></mrow><mn>3</mn></mfrac></math>", contracted: true, braille: "⠰⠷⠼⠃⠐⠤⠼⠑⠨⠌⠼⠉⠾"),
        GuideExample(section: "GTM 7.2", label: "6 m^2", mathML: "<math><mn>6</mn><mspace/><msup><mi>m</mi><mn>2</mn></msup></math>", contracted: true, braille: "⠼⠋⠀⠍⠰⠔⠼⠃"),
        GuideExample(section: "GTM 7.2", label: "P_1", mathML: "<math><msub><mi>P</mi><mn>1</mn></msub></math>", contracted: true, braille: "⠠⠏⠰⠢⠼⠁"),
        GuideExample(section: "GTM 7.2", label: "H_2O", mathML: "<math><msub><mi>H</mi><mn>2</mn></msub><mi>O</mi></math>", contracted: true, braille: "⠠⠓⠰⠢⠼⠃⠠⠕"),
        GuideExample(section: "GTM 7.3", label: "x^2 y", mathML: "<math><msup><mi>x</mi><mn>2</mn></msup><mi>y</mi></math>", contracted: true, braille: "⠭⠰⠔⠼⠃⠽"),
        GuideExample(section: "GTM 7.3", label: "x^(2y)", mathML: "<math><msup><mi>x</mi><mrow><mn>2</mn><mi>y</mi></mrow></msup></math>", contracted: true, braille: "⠰⠰⠭⠔⠣⠼⠃⠽⠜"),
        GuideExample(section: "GTM 7.3", label: "x^y + 1", mathML: "<math><msup><mi>x</mi><mi>y</mi></msup><mo>+</mo><mn>1</mn></math>", contracted: true, braille: "⠭⠰⠔⠽⠐⠖⠼⠁"),
        GuideExample(section: "GTM 7.3", label: "x^(y+1)", mathML: "<math><msup><mi>x</mi><mrow><mi>y</mi><mo>+</mo><mn>1</mn></mrow></msup></math>", contracted: true, braille: "⠰⠰⠭⠔⠣⠽⠐⠖⠼⠁⠜"),
        GuideExample(section: "GTM 7.3", label: "x^(y+1) + 3", mathML: "<math><msup><mi>x</mi><mrow><mi>y</mi><mo>+</mo><mn>1</mn></mrow></msup><mo>+</mo><mn>3</mn></math>", contracted: true, braille: "⠰⠰⠭⠔⠣⠽⠐⠖⠼⠁⠜⠐⠖⠼⠉"),
        GuideExample(section: "GTM 7.3", label: "x^(2/3)", mathML: "<math><msup><mi>x</mi><mfrac><mn>2</mn><mn>3</mn></mfrac></msup></math>", contracted: true, braille: "⠭⠰⠔⠼⠃⠌⠉"),
        GuideExample(section: "GTM 7.3", label: "x^2 / 3", mathML: "<math><mfrac><msup><mi>x</mi><mn>2</mn></msup><mn>3</mn></mfrac></math>", contracted: true, braille: "⠰⠰⠷⠭⠔⠼⠃⠨⠌⠼⠉⠾"),
        GuideExample(section: "GTM 7.3", label: "x^(1/2 y)", mathML: "<math><msup><mi>x</mi><mrow><mfrac><mn>1</mn><mn>2</mn></mfrac><mi>y</mi></mrow></msup></math>", contracted: true, braille: "⠰⠰⠭⠔⠣⠼⠁⠌⠃⠽⠜"),
        GuideExample(section: "GTM 7.3", label: "x^(1/2) y", mathML: "<math><msup><mi>x</mi><mfrac><mn>1</mn><mn>2</mn></mfrac></msup><mi>y</mi></math>", contracted: true, braille: "⠭⠰⠔⠼⠁⠌⠃⠽"),
        GuideExample(section: "GTM 7.4", label: "e^(x^2)", mathML: "<math><msup><mi>e</mi><msup><mi>x</mi><mn>2</mn></msup></msup></math>", contracted: true, braille: "⠰⠰⠑⠔⠣⠭⠔⠼⠃⠜"),
        GuideExample(section: "GTM 7.4", label: "e^((x^2))", mathML: "<math><msup><mi>e</mi><mrow><mo>(</mo><msup><mi>x</mi><mn>2</mn></msup><mo>)</mo></mrow></msup></math>", contracted: true, braille: "⠰⠰⠑⠔⠐⠣⠭⠔⠼⠃⠐⠜"),
        GuideExample(section: "GTM 7.4", label: "P_(x_i)", mathML: "<math><msub><mi>P</mi><msub><mi>x</mi><mi>i</mi></msub></msub></math>", contracted: true, braille: "⠰⠰⠠⠏⠢⠣⠭⠢⠊⠜"),
        GuideExample(section: "GTM 7.5", label: "0.0045 = 4.5 * 10^-3", mathML: "<math><mn>0.0045</mn><mo>=</mo><mn>4.5</mn><mo>×</mo><msup><mn>10</mn><mrow><mo>−</mo><mn>3</mn></mrow></msup></math>", contracted: true, braille: "⠼⠚⠲⠚⠚⠙⠑⠀⠐⠶⠀⠼⠙⠲⠑⠐⠦⠼⠁⠚⠔⠣⠐⠤⠼⠉⠜"),
        GuideExample(section: "GTM 7.5", label: "a^(-2b)", mathML: "<math><msup><mi>a</mi><mrow><mo>−</mo><mn>2</mn><mi>b</mi></mrow></msup></math>", contracted: true, braille: "⠰⠰⠁⠔⠣⠐⠤⠼⠃⠰⠃⠜"),
        GuideExample(section: "GTM 7.6", label: "H+", mathML: "<math><msup><mi>H</mi><mo>+</mo></msup></math>", contracted: true, braille: "⠠⠓⠰⠔⠐⠖"),
        GuideExample(section: "GTM 7.6", label: "Cl-", mathML: "<math><msup><mi>Cl</mi><mo>−</mo></msup></math>", contracted: true, braille: "⠠⠉⠇⠰⠔⠐⠤"),
        GuideExample(section: "GTM 7.6", label: "Ca^(2+)", mathML: "<math><msup><mi>Ca</mi><mrow><mn>2</mn><mo>+</mo></mrow></msup></math>", contracted: true, braille: "⠰⠰⠠⠉⠁⠔⠣⠼⠃⠐⠖⠜"),
        GuideExample(section: "GTM 7.7", label: "x_1^2 = y_2^3", mathML: "<math><msubsup><mi>x</mi><mn>1</mn><mn>2</mn></msubsup><mo>=</mo><msubsup><mi>y</mi><mn>2</mn><mn>3</mn></msubsup></math>", contracted: true, braille: "⠰⠰⠰⠭⠢⠼⠁⠔⠼⠃⠀⠐⠶⠀⠽⠢⠼⠃⠔⠼⠉⠰⠄"),
        GuideExample(section: "GTM 7.7", label: "x^2_k", mathML: "<math><msub><msup><mi>x</mi><mn>2</mn></msup><mi>k</mi></msub></math>", contracted: true, braille: "⠰⠰⠭⠔⠼⠃⠢⠅"),
        GuideExample(section: "GTM 16.3", label: "238_92 U", mathML: "<math><mmultiscripts><mi>U</mi><mprescripts/><mn>92</mn><mn>238</mn></mmultiscripts></math>", contracted: true, braille: "⠰⠢⠼⠊⠃⠔⠼⠃⠉⠓⠠⠥"),
        GuideExample(section: "GTM 7.9", label: "sum_{x=1}^n x_i^2", mathML: "<math><munderover><mo>∑</mo><mrow><mi>x</mi><mo>=</mo><mn>1</mn></mrow><mi>n</mi></munderover><msubsup><mi>x</mi><mi>i</mi><mn>2</mn></msubsup></math>", contracted: true, braille: "⠰⠰⠠⠨⠎⠨⠢⠣⠭⠐⠶⠼⠁⠜⠨⠔⠝⠭⠢⠊⠔⠼⠃"),
        GuideExample(section: "GTM 8.1", label: "sqrt(9) = 3", mathML: "<math><msqrt><mn>9</mn></msqrt><mo>=</mo><mn>3</mn></math>", contracted: true, braille: "⠰⠩⠼⠊⠬⠀⠐⠶⠀⠼⠉"),
        GuideExample(section: "RUEB 11.5.1", label: "sqrt(x^2 + y^2)", mathML: "<math><msqrt><msup><mi>x</mi><mn>2</mn></msup><mo>+</mo><msup><mi>y</mi><mn>2</mn></msup></msqrt></math>", contracted: true, braille: "⠰⠰⠩⠭⠔⠼⠃⠐⠖⠽⠔⠼⠃⠬"),
        GuideExample(section: "GTM 8.1", label: "r = sqrt(x^2 + y^2)", mathML: "<math><mi>r</mi><mo>=</mo><msqrt><msup><mi>x</mi><mn>2</mn></msup><mo>+</mo><msup><mi>y</mi><mn>2</mn></msup></msqrt></math>", contracted: true, braille: "⠰⠰⠰⠗⠀⠐⠶⠀⠩⠭⠔⠼⠃⠐⠖⠽⠔⠼⠃⠬⠰⠄"),
        GuideExample(section: "GTM 8.1", label: "sqrt((783.2 * 6.547) / 0.4628)", mathML: "<math><msqrt><mfrac><mrow><mn>783.2</mn><mo>×</mo><mn>6.547</mn></mrow><mn>0.4628</mn></mfrac></msqrt></math>", contracted: true, braille: "⠰⠰⠩⠷⠼⠛⠓⠉⠲⠃⠐⠦⠼⠋⠲⠑⠙⠛⠨⠌⠼⠚⠲⠙⠋⠃⠓⠾⠬"),
        GuideExample(section: "GTM 8.2", label: "cbrt(8) = 2", mathML: "<math><mroot><mn>8</mn><mn>3</mn></mroot><mo>=</mo><mn>2</mn></math>", contracted: true, braille: "⠰⠰⠩⠔⠼⠉⠼⠓⠬⠀⠐⠶⠀⠼⠃"),
        GuideExample(section: "GTM 8.2", label: "mn-th root of xy", mathML: "<math><mroot><mrow><mi>x</mi><mi>y</mi></mrow><mrow><mi>m</mi><mi>n</mi></mrow></mroot></math>", contracted: true, braille: "⠰⠰⠩⠔⠣⠍⠝⠜⠭⠽⠬"),
        GuideExample(section: "GTM 8.2", label: "81^(3/4) = (4thrt(81))^3 = (sqrt(sqrt(81)))^3 = (sqrt(9))^3 = 3^3 = 27", mathML: "<math><msup><mn>81</mn><mfrac><mn>3</mn><mn>4</mn></mfrac></msup><mo>=</mo><msup><mrow><mo>(</mo><mroot><mn>81</mn><mn>4</mn></mroot><mo>)</mo></mrow><mn>3</mn></msup><mo>=</mo><msup><mrow><mo>(</mo><msqrt><msqrt><mn>81</mn></msqrt></msqrt><mo>)</mo></mrow><mn>3</mn></msup><mo>=</mo><msup><mrow><mo>(</mo><msqrt><mn>9</mn></msqrt><mo>)</mo></mrow><mn>3</mn></msup><mo>=</mo><msup><mn>3</mn><mn>3</mn></msup><mo>=</mo><mn>27</mn></math>", contracted: true, braille: "⠰⠰⠰⠼⠓⠁⠔⠼⠉⠌⠙⠀⠐⠶⠀⠐⠣⠩⠔⠼⠙⠼⠓⠁⠬⠐⠜⠔⠼⠉⠀⠐⠶⠀⠐⠣⠩⠩⠼⠓⠁⠬⠬⠐⠜⠔⠼⠉⠀⠐⠶⠀⠐⠣⠩⠼⠊⠬⠐⠜⠔⠼⠉⠀⠐⠶⠀⠼⠉⠔⠼⠉⠀⠐⠶⠀⠼⠃⠛⠰⠄"),
        GuideExample(section: "GTM 9.3.1", label: "Sin 30", mathML: "<math><mi>Sin</mi><mo>&#x2061;</mo><mn>30</mn></math>", contracted: true, braille: "⠠⠎⠔⠼⠉⠚"),
        GuideExample(section: "GTM 9.3.1", label: "3 tan 45 deg", mathML: "<math><mn>3</mn><mi>tan</mi><mo>&#x2061;</mo><mn>45</mn><mo>°</mo></math>", contracted: true, braille: "⠼⠉⠞⠁⠝⠼⠙⠑⠘⠚"),
        GuideExample(section: "GTM 9.3.1", label: "4 cos 5x", mathML: "<math><mn>4</mn><mi>cos</mi><mo>&#x2061;</mo><mn>5</mn><mi>x</mi></math>", contracted: true, braille: "⠼⠙⠰⠉⠕⠎⠼⠑⠭"),
        GuideExample(section: "GTM 9.3.2", label: "log y", mathML: "<math><mi>log</mi><mo>&#x2061;</mo><mi>y</mi></math>", contracted: true, braille: "⠇⠕⠛⠀⠰⠽"),
        GuideExample(section: "GTM 9.3.2", label: "sin theta", mathML: "<math><mi>sin</mi><mo>&#x2061;</mo><mi>θ</mi></math>", contracted: true, braille: "⠎⠔⠨⠹"),
        GuideExample(section: "GTM 9.3.2", label: "Sec A", mathML: "<math><mi>Sec</mi><mo>&#x2061;</mo><mi>A</mi></math>", contracted: true, braille: "⠠⠎⠑⠉⠠⠁"),
        GuideExample(section: "GTM 9.3.2", label: "log(x + y)", mathML: "<math><mi>log</mi><mo>&#x2061;</mo><mo>(</mo><mi>x</mi><mo>+</mo><mi>y</mi><mo>)</mo></math>", contracted: true, braille: "⠇⠕⠛⠐⠣⠭⠐⠖⠽⠐⠜"),
        GuideExample(section: "GTM 9.3.3", label: "x sin 60", mathML: "<math><mi>x</mi><mi>sin</mi><mo>&#x2061;</mo><mn>60</mn></math>", contracted: true, braille: "⠰⠭⠀⠎⠔⠼⠋⠚"),
        GuideExample(section: "GTM 9.3.3", label: "x Sin 60", mathML: "<math><mi>x</mi><mi>Sin</mi><mo>&#x2061;</mo><mn>60</mn></math>", contracted: true, braille: "⠭⠠⠎⠔⠼⠋⠚"),
        GuideExample(section: "GTM 9.3.3", label: "X log y", mathML: "<math><mi>X</mi><mi>log</mi><mo>&#x2061;</mo><mi>y</mi></math>", contracted: true, braille: "⠰⠠⠭⠀⠇⠕⠛⠀⠰⠽"),
        GuideExample(section: "GTM 9.3.3", label: "x Log y", mathML: "<math><mi>x</mi><mi>Log</mi><mo>&#x2061;</mo><mi>y</mi></math>", contracted: true, braille: "⠭⠠⠇⠕⠛⠀⠰⠽"),
        GuideExample(section: "GTM 9.3.3", label: "sin(A + B) = sin A cos B + cos A sin B", mathML: "<math><mi>sin</mi><mo>&#x2061;</mo><mo>(</mo><mi>A</mi><mo>+</mo><mi>B</mi><mo>)</mo><mo>=</mo><mi>sin</mi><mo>&#x2061;</mo><mi>A</mi><mi>cos</mi><mo>&#x2061;</mo><mi>B</mi><mo>+</mo><mi>cos</mi><mo>&#x2061;</mo><mi>A</mi><mi>sin</mi><mo>&#x2061;</mo><mi>B</mi></math>", contracted: true, braille: "⠎⠔⠐⠣⠠⠁⠐⠖⠠⠃⠐⠜⠀⠐⠶⠀⠎⠔⠠⠁⠀⠉⠕⠎⠠⠃⠐⠖⠉⠕⠎⠠⠁⠀⠎⠔⠠⠃"),
        GuideExample(section: "GTM 9.3.3", label: "sin 2 beta = 2 sin beta cos beta", mathML: "<math><mi>sin</mi><mo>&#x2061;</mo><mn>2</mn><mi>β</mi><mo>=</mo><mn>2</mn><mi>sin</mi><mo>&#x2061;</mo><mi>β</mi><mi>cos</mi><mo>&#x2061;</mo><mi>β</mi></math>", contracted: true, braille: "⠎⠔⠼⠃⠨⠃⠀⠐⠶⠀⠼⠃⠎⠊⠝⠨⠃⠉⠕⠎⠨⠃"),
        GuideExample(section: "GTM 9.5", label: "3 log x", mathML: "<math><mn>3</mn><mi>log</mi><mo>&#x2061;</mo><mi>x</mi></math>", contracted: true, braille: "⠼⠉⠇⠕⠛⠀⠰⠭"),
        GuideExample(section: "GTM 9.5", label: "ln e = 1", mathML: "<math><mi>ln</mi><mo>&#x2061;</mo><mi>e</mi><mo>=</mo><mn>1</mn></math>", contracted: true, braille: "⠇⠝⠀⠰⠑⠀⠐⠶⠀⠼⠁"),
        GuideExample(section: "GTM 9.6", label: "Lim_{x->a} f(x) = 1", mathML: "<math><munder><mi>Lim</mi><mrow><mi>x</mi><mo>→</mo><mi>a</mi></mrow></munder><mi>f</mi><mo>(</mo><mi>x</mi><mo>)</mo><mo>=</mo><mn>1</mn></math>", contracted: true, braille: "⠰⠰⠠⠇⠊⠍⠨⠢⠣⠭⠳⠕⠁⠜⠋⠐⠣⠭⠐⠜⠀⠐⠶⠀⠼⠁"),
        GuideExample(section: "GTM 9.6", label: "limit_{theta->0} (sin theta / theta) = 1", mathML: "<math><munder><mi>limit</mi><mrow><mi>θ</mi><mo>→</mo><mn>0</mn></mrow></munder><mfrac><mrow><mi>sin</mi><mo>&#x2061;</mo><mi>θ</mi></mrow><mi>θ</mi></mfrac><mo>=</mo><mn>1</mn></math>", contracted: true, braille: "⠰⠰⠇⠊⠍⠊⠞⠨⠢⠣⠨⠹⠳⠕⠼⠚⠜⠷⠎⠊⠝⠨⠹⠨⠌⠨⠹⠾⠀⠐⠶⠀⠼⠁"),
        GuideExample(section: "GTM 9.8", label: "arg(z_1 z_2) = arg z_1 + arg z_2", mathML: "<math><mi>arg</mi><mo>&#x2061;</mo><mo>(</mo><msub><mi>z</mi><mn>1</mn></msub><msub><mi>z</mi><mn>2</mn></msub><mo>)</mo><mo>=</mo><mi>arg</mi><mo>&#x2061;</mo><msub><mi>z</mi><mn>1</mn></msub><mo>+</mo><mi>arg</mi><mo>&#x2061;</mo><msub><mi>z</mi><mn>2</mn></msub></math>", contracted: true, braille: "⠰⠰⠰⠁⠗⠛⠐⠣⠵⠢⠼⠁⠵⠢⠼⠃⠐⠜⠀⠐⠶⠀⠁⠗⠛⠀⠵⠢⠼⠁⠐⠖⠁⠗⠛⠀⠵⠢⠼⠃⠰⠄"),
        GuideExample(section: "GTM 10", label: "A = {1, 2, 3, 4}", mathML: "<math><mi>A</mi><mo>=</mo><mo>{</mo><mn>1</mn><mo>,</mo><mn>2</mn><mo>,</mo><mn>3</mn><mo>,</mo><mn>4</mn><mo>}</mo></math>", contracted: true, braille: "⠠⠁⠀⠐⠶⠀⠸⠣⠼⠁⠂⠀⠼⠃⠂⠀⠼⠉⠂⠀⠼⠙⠸⠜"),
        GuideExample(section: "GTM 10", label: "B = {2, 4, 5, 8}", mathML: "<math><mi>B</mi><mo>=</mo><mo>{</mo><mn>2</mn><mo>,</mo><mn>4</mn><mo>,</mo><mn>5</mn><mo>,</mo><mn>8</mn><mo>}</mo></math>", contracted: true, braille: "⠰⠠⠃⠀⠐⠶⠀⠸⠣⠼⠃⠂⠀⠼⠙⠂⠀⠼⠑⠂⠀⠼⠓⠸⠜"),
        GuideExample(section: "GTM 10", label: "3 in A cap B", mathML: "<math><mn>3</mn><mo>∈</mo><mi>A</mi><mo>∩</mo><mi>B</mi></math>", contracted: true, braille: "⠼⠉⠀⠘⠑⠀⠠⠁⠨⠦⠠⠃"),
        GuideExample(section: "GTM 10", label: "A cap B subset A cup B", mathML: "<math><mi>A</mi><mo>∩</mo><mi>B</mi><mo>⊂</mo><mi>A</mi><mo>∪</mo><mi>B</mi></math>", contracted: true, braille: "⠠⠁⠨⠦⠠⠃⠀⠘⠣⠀⠠⠁⠨⠖⠠⠃"),
        GuideExample(section: "GTM 10", label: "A' cup B' = (A cap B)'", mathML: "<math><msup><mi>A</mi><mo>′</mo></msup><mo>∪</mo><msup><mi>B</mi><mo>′</mo></msup><mo>=</mo><msup><mrow><mo>(</mo><mi>A</mi><mo>∩</mo><mi>B</mi><mo>)</mo></mrow><mo>′</mo></msup></math>", contracted: true, braille: "⠰⠰⠰⠠⠁⠶⠨⠖⠠⠃⠶⠀⠐⠶⠀⠐⠣⠠⠁⠨⠦⠠⠃⠐⠜⠶⠰⠄"),
        GuideExample(section: "GTM 10", label: "[(p or q) and not p] |- q", mathML: "<math><mo>[</mo><mo>(</mo><mi>p</mi><mo>∨</mo><mi>q</mi><mo>)</mo><mo>∧</mo><mo>¬</mo><mi>p</mi><mo>]</mo><mo>⊢</mo><mi>q</mi></math>", contracted: true, braille: "⠰⠰⠰⠨⠣⠐⠣⠏⠈⠖⠟⠐⠜⠈⠦⠈⠹⠏⠨⠜⠀⠸⠒⠀⠟⠰⠄"),
        GuideExample(section: "GTM 11.5.1", label: "dy / dx", mathML: "<math><mfrac><mrow><mi>d</mi><mi>y</mi></mrow><mrow><mi>d</mi><mi>x</mi></mrow></mfrac></math>", contracted: true, braille: "⠰⠰⠷⠙⠽⠨⠌⠙⠭⠾"),
        GuideExample(section: "GTM 11.5.1", label: "partial y / partial x", mathML: "<math><mfrac><mrow><mo>∂</mo><mi>y</mi></mrow><mrow><mo>∂</mo><mi>x</mi></mrow></mfrac></math>", contracted: true, braille: "⠰⠰⠷⠈⠙⠽⠨⠌⠈⠙⠭⠾"),
        GuideExample(section: "GTM 11.5.1", label: "f'(x)", mathML: "<math><msup><mi>f</mi><mo>′</mo></msup><mo>(</mo><mi>x</mi><mo>)</mo></math>", contracted: true, braille: "⠰⠰⠋⠶⠐⠣⠭⠐⠜"),
        GuideExample(section: "GTM 11.5.2", label: "int_2^3 (2x + 1) dx", mathML: "<math><msubsup><mo>∫</mo><mn>2</mn><mn>3</mn></msubsup><mo>(</mo><mn>2</mn><mi>x</mi><mo>+</mo><mn>1</mn><mo>)</mo><mi>d</mi><mi>x</mi></math>", contracted: true, braille: "⠰⠰⠰⠮⠢⠼⠃⠔⠼⠉⠐⠣⠼⠃⠭⠐⠖⠼⠁⠐⠜⠙⠭⠰⠄"),
        GuideExample(section: "GTM 11.5.3", label: "nCr = binom(n,r) = n! / (r!(n-r)!)", mathML: "<math><mmultiscripts><mi>C</mi><mi>r</mi><none/><mprescripts/><none/><mi>n</mi></mmultiscripts><mo>=</mo><mo>(</mo><mfrac linethickness=\"0\"><mi>n</mi><mi>r</mi></mfrac><mo>)</mo><mo>=</mo><mfrac><mrow><mi>n</mi><mo>!</mo></mrow><mrow><mi>r</mi><mo>!</mo><mo>(</mo><mi>n</mi><mo>−</mo><mi>r</mi><mo>)</mo><mo>!</mo></mrow></mfrac></math>", contracted: true, braille: "⠰⠰⠰⠔⠝⠠⠉⠢⠗⠀⠐⠶⠀⠐⠣⠝⠻⠗⠐⠜⠀⠐⠶⠀⠷⠝⠖⠨⠌⠗⠖⠐⠣⠝⠐⠤⠗⠐⠜⠖⠾⠰⠄"),
        GuideExample(section: "GTM 11.5.5", label: "forall y in Y exists x in X", mathML: "<math><mo>∀</mo><mi>y</mi><mo>∈</mo><mi>Y</mi><mspace/><mo>∃</mo><mi>x</mi><mo>∈</mo><mi>X</mi></math>", contracted: true, braille: "⠰⠰⠰⠘⠁⠽⠀⠘⠑⠀⠠⠽⠀⠘⠢⠭⠀⠘⠑⠀⠠⠭⠰⠄"),
        GuideExample(section: "GTM 11.5.6", label: "{(x, y) | x + y = 6}", mathML: "<math><mo>{</mo><mo>(</mo><mi>x</mi><mo>,</mo><mi>y</mi><mo>)</mo><mo>|</mo><mi>x</mi><mo>+</mo><mi>y</mi><mo>=</mo><mn>6</mn><mo>}</mo></math>", contracted: true, braille: "⠰⠰⠰⠸⠣⠐⠣⠭⠂⠀⠽⠐⠜⠀⠸⠳⠀⠭⠐⠖⠽⠀⠐⠶⠀⠼⠋⠸⠜⠰⠄"),
        GuideExample(section: "GTM 11.7", label: "Greek lowercase alpha..omega", mathML: "<math><mi>α</mi><mi>β</mi><mi>γ</mi><mi>δ</mi><mi>ε</mi><mi>ζ</mi><mi>η</mi><mi>θ</mi><mi>ι</mi><mi>κ</mi><mi>λ</mi><mi>μ</mi><mi>ν</mi><mi>ξ</mi><mi>ο</mi><mi>π</mi><mi>ρ</mi><mi>σ</mi><mi>τ</mi><mi>υ</mi><mi>φ</mi><mi>χ</mi><mi>ψ</mi><mi>ω</mi></math>", contracted: true, braille: "⠨⠁⠨⠃⠨⠛⠨⠙⠨⠑⠨⠵⠨⠱⠨⠹⠨⠊⠨⠅⠨⠇⠨⠍⠨⠝⠨⠭⠨⠕⠨⠏⠨⠗⠨⠎⠨⠞⠨⠥⠨⠋⠨⠯⠨⠽⠨⠺"),
        GuideExample(section: "GTM 11.7", label: "Greek uppercase Delta Sigma Pi Omega", mathML: "<math><mi>Δ</mi><mo>+</mo><mi>Σ</mi><mo>+</mo><mi>Π</mi><mo>+</mo><mi>Ω</mi></math>", contracted: true, braille: "⠠⠨⠙⠐⠖⠠⠨⠎⠐⠖⠠⠨⠏⠐⠖⠠⠨⠺"),
        GuideExample(section: "GTM 12.1", label: "x bar", mathML: "<math><mover accent=\"true\"><mi>x</mi><mo>¯</mo></mover></math>", contracted: true, braille: "⠭⠰⠱"),
        GuideExample(section: "GTM 12.1", label: "x + y bar under", mathML: "<math><munder accentunder=\"true\"><mrow><mi>x</mi><mo>+</mo><mi>y</mi></mrow><mo>_</mo></munder></math>", contracted: true, braille: "⠰⠰⠣⠭⠐⠖⠽⠜⠠⠱"),
        GuideExample(section: "GTM 12.1", label: "x dot", mathML: "<math><mover accent=\"true\"><mi>x</mi><mo>˙</mo></mover></math>", contracted: true, braille: "⠭⠘⠲"),
        GuideExample(section: "GTM 12.1", label: "x double dot", mathML: "<math><mover accent=\"true\"><mi>x</mi><mo>¨</mo></mover></math>", contracted: true, braille: "⠰⠰⠭⠨⠔⠣⠲⠲⠜"),
        GuideExample(section: "GTM 12.1", label: "AB hat C", mathML: "<math><mi>A</mi><mover accent=\"true\"><mi>B</mi><mo>^</mo></mover><mi>C</mi></math>", contracted: true, braille: "⠰⠰⠠⠁⠠⠃⠐⠱⠠⠉"),
        GuideExample(section: "GTM 12.2", label: "x^(y bar)", mathML: "<math><msup><mi>x</mi><mover accent=\"true\"><mi>y</mi><mo>¯</mo></mover></msup></math>", contracted: true, braille: "⠰⠰⠭⠔⠣⠽⠱⠜"),
        GuideExample(section: "GTM 12.2", label: "bar(x^y)", mathML: "<math><mover accent=\"true\"><msup><mi>x</mi><mi>y</mi></msup><mo>¯</mo></mover></math>", contracted: true, braille: "⠰⠰⠣⠭⠔⠽⠜⠱"),
        GuideExample(section: "GTM 13.1", label: "n -> 0", mathML: "<math><mi>n</mi><mo>→</mo><mn>0</mn></math>", contracted: true, braille: "⠰⠰⠰⠝⠀⠳⠕⠀⠼⠚⠰⠄"),
        GuideExample(section: "GTM 13.2", label: "=>", mathML: "<math><mo>⇒</mo></math>", contracted: true, braille: "⠰⠳⠶⠶⠕"),
        GuideExample(section: "GTM 13.3", label: "<->", mathML: "<math><mo>↔</mo></math>", contracted: true, braille: "⠰⠳⠺⠗⠕"),
        GuideExample(section: "GTM 13.3", label: "|->", mathML: "<math><mo>↦</mo></math>", contracted: true, braille: "⠰⠳⠳⠗⠕"),
        GuideExample(section: "GTM 15.6", label: "p bar under", mathML: "<math><munder accentunder=\"true\"><mi>p</mi><mo>_</mo></munder></math>", contracted: true, braille: "⠏⠠⠱"),
        GuideExample(section: "GTM 15.6", label: "p bar over", mathML: "<math><mover accent=\"true\"><mi>p</mi><mo>¯</mo></mover></math>", contracted: true, braille: "⠏⠰⠱"),
        GuideExample(section: "GTM 15.6", label: "AB arrow over", mathML: "<math><mover accent=\"true\"><mrow><mi>A</mi><mi>B</mi></mrow><mo>→</mo></mover></math>", contracted: true, braille: "⠰⠰⠣⠠⠠⠁⠃⠜⠘⠱"),
        GuideExample(section: "GTM 15.6", label: "AB bar under", mathML: "<math><munder accentunder=\"true\"><mrow><mi>A</mi><mi>B</mi></mrow><mo>_</mo></munder></math>", contracted: true, braille: "⠰⠰⠣⠠⠠⠁⠃⠜⠠⠱"),
        GuideExample(section: "GTM 15.2", label: "I = [[1, 0], [0, 1]]", mathML: "<math><mi>I</mi><mo>=</mo><mo>(</mo><mtable><mtr><mtd><mn>1</mn></mtd><mtd><mn>0</mn></mtd></mtr><mtr><mtd><mn>0</mn></mtd><mtd><mn>1</mn></mtd></mtr></mtable><mo>)</mo></math>", contracted: true, braille: "⠠⠊⠀⠐⠶⠀⠠⠐⠣⠼⠁⠀⠼⠚⠠⠐⠜\n⠀⠀⠀⠀⠀⠀⠠⠐⠣⠼⠚⠀⠼⠁⠠⠐⠜"),
        GuideExample(section: "GTM 15.2", label: "[[a, -b], [-c, d]]", mathML: "<math><mo>(</mo><mtable><mtr><mtd><mi>a</mi></mtd><mtd><mo>−</mo><mi>b</mi></mtd></mtr><mtr><mtd><mo>−</mo><mi>c</mi></mtd><mtd><mi>d</mi></mtd></mtr></mtable><mo>)</mo></math>", contracted: true, braille: "⠠⠐⠣⠀⠀⠁⠀⠐⠤⠃⠠⠐⠜\n⠠⠐⠣⠐⠤⠉⠀⠀⠀⠙⠠⠐⠜"),
        GuideExample(section: "GTM 15.3", label: "|P| = det[[a, b], [c, d]] = ad - bc", mathML: "<math><mo>|</mo><mi>P</mi><mo>|</mo><mo>=</mo><mo>|</mo><mtable><mtr><mtd><mi>a</mi></mtd><mtd><mi>b</mi></mtd></mtr><mtr><mtd><mi>c</mi></mtd><mtd><mi>d</mi></mtd></mtr></mtable><mo>|</mo><mo>=</mo><mi>a</mi><mi>d</mi><mo>−</mo><mi>b</mi><mi>c</mi></math>", contracted: true, braille: "⠰⠰⠰⠸⠳⠠⠏⠸⠳⠀⠐⠶⠀⠠⠸⠳⠁⠀⠃⠸⠳⠀⠐⠶⠀⠁⠙⠐⠤⠃⠉⠰⠄\n⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠠⠸⠳⠉⠀⠙⠸⠳"),
        GuideExample(section: "GTM 15.6", label: "p_ = (2; -1)", mathML: "<math><munder accentunder=\"true\"><mi>p</mi><mo>_</mo></munder><mo>=</mo><mo>(</mo><mtable><mtr><mtd><mn>2</mn></mtd></mtr><mtr><mtd><mo>−</mo><mn>1</mn></mtd></mtr></mtable><mo>)</mo></math>", contracted: true, braille: "⠏⠠⠱⠀⠐⠶⠀⠠⠐⠣⠀⠀⠼⠃⠠⠐⠜\n⠀⠀⠀⠀⠀⠀⠀⠠⠐⠣⠐⠤⠼⠁⠠⠐⠜"),
        GuideExample(section: "GTM 15.7", label: "system { x + 2y = 7 ; 2x - y = -4", mathML: "<math><mo>{</mo><mtable><mtr><mtd><mi>x</mi><mo>+</mo><mn>2</mn><mi>y</mi><mo>=</mo><mn>7</mn></mtd></mtr><mtr><mtd><mn>2</mn><mi>x</mi><mo>−</mo><mi>y</mi><mo>=</mo><mo>−</mo><mn>4</mn></mtd></mtr></mtable></math>", contracted: true, braille: "⠠⠸⠣⠀⠀⠭⠐⠖⠼⠃⠽⠀⠐⠶⠀⠼⠛\n⠠⠸⠣⠼⠃⠭⠐⠤⠀⠰⠽⠀⠐⠶⠀⠐⠤⠼⠙"),
        GuideExample(section: "GTM 15.7", label: "piecewise f(x) = { 0 if x < 0 ; x^2 if x > 0", mathML: "<math><mi>f</mi><mo>(</mo><mi>x</mi><mo>)</mo><mo>=</mo><mo>{</mo><mtable><mtr><mtd><mn>0</mn><mspace/><mtext>if</mtext><mspace/><mi>x</mi><mo>&lt;</mo><mn>0</mn></mtd></mtr><mtr><mtd><msup><mi>x</mi><mn>2</mn></msup><mspace/><mtext>if</mtext><mspace/><mi>x</mi><mo>&gt;</mo><mn>0</mn></mtd></mtr></mtable></math>", contracted: true, braille: "⠰⠰⠰⠋⠐⠣⠭⠐⠜⠀⠐⠶⠀⠠⠸⠣⠼⠚⠀⠊⠋⠀⠭⠀⠈⠣⠀⠼⠚\n⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠀⠠⠸⠣⠭⠔⠼⠃⠀⠊⠋⠀⠭⠀⠈⠜⠀⠼⠚⠰⠄"),
    ]

    /// Every guide example carries well-formed MathML and valid six-dot Unicode braille.
    func testGuideExamplesTableIsWellFormed() {
        XCTAssertGreaterThanOrEqual(Self.guideExamples.count, 120)
        for example in Self.guideExamples {
            XCTAssertNotNil(EquationXML.parsed(Data(example.mathML.utf8), forSpeech: true)?.reader.root, "\(example.section): \(example.label)")
            XCTAssertFalse(example.braille.isEmpty, "\(example.section): \(example.label)")
            for scalar in example.braille.unicodeScalars where scalar != "\n" {
                XCTAssertTrue(BrailleCells.isPattern(scalar), "\(example.section): \(example.label)")
                XCTAssertFalse(BrailleCells.usesEightDots(scalar), "\(example.section): \(example.label)")
            }
        }
    }

    /// The 2014 cells stay in the table. Apply GTM 1.7.3 (July 2025) to each
    /// expression on its own. A number sets grade 1 to the next space (6.5.1).
    /// In 11.5.2 the integral is only the first line of a longer worked solution.
    private static let revised2025Grade1Examples: [String: String] = [
        "GTM 7.7|x_1^2 = y_2^3": "⠭⠰⠢⠼⠁⠔⠼⠃⠀⠐⠶⠀⠽⠰⠢⠼⠃⠔⠼⠉",
        "GTM 7.7|x^2_k": "⠭⠰⠔⠼⠃⠢⠅",
        "GTM 7.9|sum_{x=1}^n x_i^2": "⠠⠨⠎⠨⠢⠰⠣⠭⠐⠶⠼⠁⠜⠨⠔⠝⠭⠢⠊⠔⠼⠃",
        "GTM 8.1|r = sqrt(x^2 + y^2)": "⠰⠗⠀⠐⠶⠀⠰⠰⠩⠭⠔⠼⠃⠐⠖⠽⠔⠼⠃⠬",
        "GTM 10|A' cup B' = (A cap B)'": "⠰⠰⠠⠁⠶⠨⠖⠠⠃⠶⠀⠐⠶⠀⠐⠣⠠⠁⠨⠦⠠⠃⠐⠜⠰⠶",
        "GTM 10|[(p or q) and not p] |- q": "⠨⠣⠐⠣⠏⠈⠖⠟⠐⠜⠈⠦⠈⠹⠏⠨⠜⠀⠸⠒⠀⠰⠟",
        "GTM 11.5.1|f'(x)": "⠋⠰⠶⠐⠣⠭⠐⠜",
        "GTM 11.5.2|int_2^3 (2x + 1) dx": "⠰⠰⠮⠢⠼⠃⠔⠼⠉⠐⠣⠼⠃⠭⠐⠖⠼⠁⠐⠜⠙⠭",
        "GTM 11.5.5|forall y in Y exists x in X": "⠘⠁⠽⠀⠘⠑⠀⠰⠠⠽⠀⠘⠢⠭⠀⠘⠑⠀⠰⠠⠭",
        "GTM 11.5.6|{(x, y) | x + y = 6}": "⠸⠣⠐⠣⠰⠭⠂⠀⠰⠽⠐⠜⠀⠸⠳⠀⠭⠐⠖⠽⠀⠐⠶⠀⠼⠋⠸⠜",
        "GTM 12.1|AB hat C": "⠠⠁⠠⠃⠰⠐⠱⠠⠉",
        "GTM 13.1|n -> 0": "⠰⠝⠀⠰⠳⠕⠀⠼⠚",
    ]

    /// Runs `UEBMathTranslator.braille` against all 219 ICEB worked examples without altering `guideExamples`.
    func testGuideExamplesMatchTranslator() {
        var exactCount = 0
        var revisedCount = 0
        var fallbackCount = 0
        for example in Self.guideExamples {
            let actual = UEBMathTranslator.braille(Data(example.mathML.utf8), contracted: example.contracted)
            if example.braille.contains("\n") {
                // Multi-line spatial matrices/systems (GTM 15) intentionally fall back to plain reading.
                XCTAssertNil(actual, "\(example.section): \(example.label)")
                fallbackCount += 1
                continue
            }
            let key = "\(example.section)|\(example.label)"
            // Export sees normalized MathML. In particular, EquationReader
            // replaces a positive mspace with a whitespace-only mtext.
            let saved = EquationXML.equation(in: Data(example.mathML.utf8))
            XCTAssertNotNil(saved, "Import dropped \(key)")
            if let saved {
                XCTAssertEqual(UEBMathTranslator.braille(Data(saved.mathML.utf8), contracted: example.contracted),
                               actual, "After import: \(key)")
            }
            if let revised = Self.revised2025Grade1Examples[key] {
                XCTAssertEqual(actual, revised, "\(example.section): \(example.label)")
                revisedCount += 1
            } else {
                XCTAssertEqual(actual, example.braille, "\(example.section): \(example.label)")
                exactCount += 1
            }
            if let cells = actual {
                XCTAssertTrue(cells.unicodeScalars.allSatisfy { BrailleCells.isPattern($0) && !BrailleCells.usesEightDots($0) })
            }
        }
        XCTAssertEqual(exactCount, 201)
        XCTAssertEqual(revisedCount, 12)
        XCTAssertEqual(fallbackCount, 6)
    }

    /// A measured angle must not read as a left brace (RUEB Appendix 3,
    /// U+2220, U+2221 and U+22BE). A dot or bar over the repeating digits
    /// belongs to those digits alone (GTM 12.1 and APH 6.2, examples 3–8).
    func testAnglesAndRecurringDecimals() {
        let examples = [
            ("<mo>∠</mo>", "⠸⠪"), ("<mo>∡</mo>", "⠨⠸⠪"),
            ("<mo>⊾</mo>", "⠼⠸⠪"), ("<mo>⦜</mo>", "⠼⠸⠪"),
            ("<mn>0.</mn><mover><mn>3</mn><mo>˙</mo></mover>", "⠼⠚⠲⠣⠼⠉⠜⠘⠲"),
            ("<mn>0.</mn><mover><mn>18</mn><mo>‾</mo></mover>", "⠼⠚⠲⠣⠼⠁⠓⠜⠱"),
            ("<mn>5.8</mn><mover><mn>122</mn><mo>‾</mo></mover>", "⠼⠑⠲⠓⠣⠼⠁⠃⠃⠜⠱"),
            ("<mn>3.</mn><mover><mn>2</mn><mo>·</mo></mover><mn>1</mn><mover><mn>3</mn><mo>·</mo></mover>",
             "⠼⠉⠲⠣⠼⠃⠜⠘⠲⠼⠁⠣⠼⠉⠜⠘⠲"),
        ]
        for (markup, expected) in examples {
            for contracted in [false, true] {
                XCTAssertEqual(UEBMathTranslator.braille(Data("<math>\(markup)</math>".utf8), contracted: contracted),
                               expected, markup)
            }
        }
    }

    /// Different publishers tag the same sign as a number, identifier or operator.
    /// The actual sign and its place in the expression determine the cells.
    func testTechnicalSymbolsInContext() {
        let examples = [
            // APH 10.1, 7.2 and 9.0. Apply GTM 1.7.3 to each sequence.
            ("<munder><mo>lim</mo><mrow><mi>n</mi><mo>→</mo><mn>∞</mn></mrow></munder>",
             "⠇⠊⠍⠨⠢⠣⠝⠳⠕⠼⠿⠜", "⠰⠰⠇⠊⠍⠨⠢⠣⠝⠳⠕⠼⠿⠜"),
            ("<msub><mi>x</mi><mi>3</mi></msub>", "⠭⠢⠼⠉", "⠭⠰⠢⠼⠉"),
            // GTM 12.1. Group the whole operand of a modifier, even if
            // the publisher wrote those three letters in one operator.
            ("<munder><mo>sup</mo><mi>y</mi></munder>", "⠣⠎⠥⠏⠜⠨⠢⠽", "⠰⠰⠣⠎⠥⠏⠜⠨⠢⠽"),
            // APH 8.2. A unary tilde is not a comparison (GTM 11.1).
            ("<mi>r</mi><mo>∧</mo><mo>∼</mo><mi>s</mi>", "⠗⠈⠦⠈⠔⠎", "⠗⠈⠦⠈⠔⠎"),
            // UKAAF B018, U+21C0, and APH 9.2. This arrow has a half barb.
            // GTM 1.7.3 needs a symbol indicator just for the arrow.
            ("<mover><mi>c</mi><mo>⇀</mo></mover>", "⠉⠨⠔⠳⠈⠗⠕", "⠉⠨⠔⠰⠳⠈⠗⠕"),
            // Australian UEB Training Manual, lesson 29. Spacing follows print.
            ("<mn>9</mn><mtext> to </mtext><mn>10</mn><mspace/><mi>kg</mi>",
             "⠼⠊⠀⠞⠕⠀⠼⠁⠚⠀⠅⠛", "⠼⠊⠀⠞⠕⠀⠼⠁⠚⠀⠅⠛"),
            ("<mn>60</mn><mspace/><mtext>mph</mtext>", "⠼⠋⠚⠀⠍⠏⠓", "⠼⠋⠚⠀⠍⠏⠓"),
            // RUEB 10.9. A product can spell a shortform ("its") or
            // its plural. The letters mst do not spell the sign for "must".
            ("<mi>x</mi><mi>s</mi>", "⠭⠎", "⠰⠭⠎"),
            ("<mi>dcv</mi>", "⠙⠉⠧", "⠰⠙⠉⠧"),
            ("<mi>dcvg</mi>", "⠙⠉⠧⠛", "⠰⠙⠉⠧⠛"),
            ("<mi>rcvg</mi>", "⠗⠉⠧⠛", "⠰⠗⠉⠧⠛"),
            ("<mi>rjcg</mi>", "⠗⠚⠉⠛", "⠰⠗⠚⠉⠛"),
            ("<mi>mst</mi>", "⠍⠎⠞", "⠍⠎⠞"),
            ("<mi>yrs</mi>", "⠽⠗⠎", "⠰⠽⠗⠎"),
            ("<mi>abs</mi>", "⠁⠃⠎", "⠁⠃⠎"),
            ("<mi>LLC</mi>", "⠠⠠⠇⠇⠉", "⠰⠠⠠⠇⠇⠉"),
            ("<mi>ozbrl</mi>", "⠕⠵⠃⠗⠇", "⠰⠰⠕⠵⠃⠗⠇"),
            ("<mi>UNSD</mi>", "⠠⠠⠥⠝⠎⠙", "⠰⠰⠠⠠⠥⠝⠎⠙"),
            ("<mi>cda</mi>", "⠉⠙⠁", "⠰⠉⠙⠁"),
            // An internal capital may interrupt the shortform itself, or
            // leave it intact in a longer name (RUEB 10.9.4).
            ("<mi>x</mi><mi>S</mi>", "⠭⠠⠎", "⠭⠠⠎"),
            ("<mi>ozBrl</mi>", "⠕⠵⠠⠃⠗⠇", "⠰⠰⠕⠵⠠⠃⠗⠇"),
            ("<mi>GrtX</mi>", "⠠⠛⠗⠞⠠⠭", "⠰⠠⠛⠗⠞⠠⠭"),
            ("<mi>QkT</mi>", "⠠⠟⠅⠠⠞", "⠰⠠⠟⠅⠠⠞"),
            // RUEB 10.12.1–2. Use ch in the hyperbolic function, but keep
            // the letters in kilowatt hours. As in arccosine (10.6.5),
            // the prefix arc and the following function keep both c's.
            ("<mi>csch</mi>", "⠉⠎⠉⠓", "⠉⠎⠡"),
            ("<mi>arccos</mi>", "⠁⠗⠉⠉⠕⠎", "⠜⠉⠉⠕⠎"),
            ("<mtext>kWh</mtext>", "⠅⠠⠺⠓", "⠅⠠⠺⠓"),
            // GTM 1.6. A string of capitals remains uncontracted.
            ("<mi>SIN</mi><mi>θ</mi>", "⠠⠠⠎⠊⠝⠨⠹", "⠠⠠⠎⠊⠝⠨⠹"),
            // Two factors and a variable are letters. A separate measurement
            // label can use the lower wordsign unless punctuation prevents it.
            ("<mi>i</mi><mi>n</mi>", "⠊⠝", "⠊⠝"),
            ("<mi>in</mi>", "⠊⠝", "⠊⠝"),
            ("<mtext>in</mtext>", "⠊⠝", "⠔"),
            // The lower wordsign for inches cannot touch a full stop (RUEB 10.5).
            ("<mn>12</mn><mspace/><mi>in.</mi>", "⠼⠁⠃⠀⠊⠝⠲", "⠼⠁⠃⠀⠊⠝⠲"),
            ("<mn>12</mn><mspace/><mi>in</mi>", "⠼⠁⠃⠀⠊⠝", "⠼⠁⠃⠀⠔"),
            // Only round, square and curly brackets allow letters to stand alone (RUEB 2.6).
            ("<mo>⟨</mo><mi>x</mi><mo>,</mo><mi>y</mi><mo>⟩</mo>",
             "⠈⠣⠭⠂⠀⠽⠈⠜", "⠈⠣⠭⠂⠀⠽⠈⠜"),
            ("<mo>|</mo><mi>x</mi><msup><mo>|</mo><mi>n</mi></msup>", "⠸⠳⠭⠸⠳⠔⠝", "⠸⠳⠭⠸⠳⠰⠔⠝"),
            // GTM 2.1, RUEB 6.6 and 11.3.1. A numeric space is dot 5,
            // also in a fraction. Publishers may split off digit groups.
            ("<mn>5 000 000</mn>", "⠼⠑⠐⠚⠚⠚⠐⠚⠚⠚", "⠼⠑⠐⠚⠚⠚⠐⠚⠚⠚"),
            ("<mn>2</mn><mspace/><mn>500</mn>", "⠼⠃⠐⠑⠚⠚", "⠼⠃⠐⠑⠚⠚"),
            ("<mn>5</mn><mspace/><mrow><mn>345</mn><mspace/><mn>620</mn></mrow>",
             "⠼⠑⠐⠉⠙⠑⠐⠋⠃⠚", "⠼⠑⠐⠉⠙⠑⠐⠋⠃⠚"),
            ("<mn>-12&#x202f;500!</mn>", "⠐⠤⠼⠁⠃⠐⠑⠚⠚⠖", "⠐⠤⠼⠁⠃⠐⠑⠚⠚⠖"),
            ("<mn>1.223</mn><mtext> </mtext><mn>991</mn><mtext> </mtext><mn>125</mn>",
             "⠼⠁⠲⠃⠃⠉⠐⠊⠊⠁⠐⠁⠃⠑", "⠼⠁⠲⠃⠃⠉⠐⠊⠊⠁⠐⠁⠃⠑"),
            ("<mfrac><mrow><mn>51</mn><mspace/><mn>840</mn></mrow><mn>3&#x202f;000</mn></mfrac>",
             "⠼⠑⠁⠐⠓⠙⠚⠌⠉⠐⠚⠚⠚", "⠼⠑⠁⠐⠓⠙⠚⠌⠉⠐⠚⠚⠚"),
            ("<msup><mi>x</mi><mrow><mn>2</mn><mspace/><mn>500</mn></mrow></msup>",
             "⠭⠔⠼⠃⠐⠑⠚⠚", "⠭⠰⠔⠼⠃⠐⠑⠚⠚"),
            ("<mn>2</mn><mspace/><mn>50</mn>", "⠼⠃⠀⠼⠑⠚", "⠼⠃⠀⠼⠑⠚"),
            // MathML can attach an exponent just to the last digit of 10.
            // The next factor after a script starts a new number (RUEB 6.2).
            ("<mn>1</mn><msup><mn>0</mn><mi>n</mi></msup>", "⠼⠁⠚⠔⠝", "⠼⠁⠚⠔⠝"),
            ("<mn>2</mn><mn>34</mn><mi>c</mi>", "⠼⠃⠉⠙⠰⠉", "⠼⠃⠉⠙⠰⠉"),
            ("<msup><mi>x</mi><mn>2</mn></msup><mn>3</mn>", "⠭⠔⠼⠃⠼⠉", "⠭⠰⠔⠼⠃⠼⠉"),
            // A final factorial has the exclamation mark's cells. Keep the
            // letter distinct from the wordsign "not" (RUEB 2.6.3, 5.7.1).
            ("<mi>n</mi><mo>!</mo>", "⠝⠖", "⠰⠝⠖"),
            // Word can put the factorial inside the number. That denominator
            // rules out a simple numeric fraction (GTM 6.1, 11.5.3).
            ("<mfrac><mn>1</mn><mn>2!</mn></mfrac>", "⠷⠼⠁⠨⠌⠼⠃⠖⠾", "⠰⠷⠼⠁⠨⠌⠼⠃⠖⠾"),
            ("<mi>q</mi><mspace/><mo>.</mo>", "⠟⠲", "⠰⠟⠲"),
            ("<mi>q</mi><mtext> </mtext><mo>,</mo><mi>r</mi>", "⠟⠂⠀⠗", "⠰⠟⠂⠀⠰⠗"),
            // RUEB 5.11 and 7.5 apply in both grades.
            ("<mo>[</mo><mo>?</mo><mo>]</mo>", "⠨⠣⠰⠦⠨⠜", "⠨⠣⠰⠦⠨⠜"),
            ("<mo>?</mo><mi>n</mi>", "⠰⠦⠝", "⠰⠦⠝"),
            ("<mi>x</mi><mo>?</mo>", "⠭⠦", "⠰⠭⠦"),
            ("<mi>x</mi><mo>.</mo>", "⠭⠲", "⠰⠭⠲"),
            // RUEB 2.6.3 and 7.3. Final punctuation leaves x standing alone.
            ("<mi>x</mi><mo>:</mo>", "⠭⠒", "⠰⠭⠒"),
            ("<mi>x</mi><mo>⋯</mo>", "⠭⠲⠲⠲", "⠰⠭⠲⠲⠲"),
            // GTM 13.2 and UKAAF B018. The encoded long shafts matter.
            ("<mi>x</mi><mo>⟶</mo><mn>0</mn>", "⠭⠀⠳⠒⠒⠒⠕⠀⠼⠚", "⠰⠭⠀⠰⠳⠒⠒⠒⠕⠀⠼⠚"),
            ("<mn>0</mn><mo>⟵</mo><mi>x</mi>", "⠼⠚⠀⠳⠒⠒⠒⠪⠀⠭", "⠼⠚⠀⠰⠳⠒⠒⠒⠪⠀⠰⠭"),
            ("<mo>⟷</mo>", "⠳⠺⠒⠒⠒⠗⠕", "⠰⠳⠺⠒⠒⠒⠗⠕"),
            ("<mo>⟹</mo>", "⠳⠶⠶⠶⠕", "⠰⠳⠶⠶⠶⠕"),
            ("<mo>⟸</mo>", "⠳⠶⠶⠶⠪", "⠰⠳⠶⠶⠶⠪"),
            ("<mo>⟺</mo>", "⠳⠺⠶⠶⠶⠗⠕", "⠰⠳⠺⠶⠶⠶⠗⠕"),
            // APH Braille Brain, Advanced Unit 7. A cross product,
            // a cancelled approximation and two distinct prime signs.
            ("<mi>a</mi><mo>⨯</mo><mi>b</mi>", "⠁⠐⠦⠃", "⠁⠐⠦⠃"),
            ("<mn>1</mn><mo>≉</mo><mn>2</mn>", "⠼⠁⠀⠘⠔⠈⠱⠀⠼⠃", "⠼⠁⠀⠘⠔⠈⠱⠀⠼⠃"),
            ("<msup><mi>B</mi><mo>′</mo></msup><mo>≅</mo><msup><mi>B</mi><mo>″</mo></msup>",
             "⠠⠃⠶⠀⠐⠸⠔⠀⠠⠃⠶⠶", "⠠⠃⠰⠶⠀⠐⠸⠔⠀⠠⠃⠰⠶⠶"),
            // RUEB 9.2.1 and GTM 11.6, 15.6. Keep a set letter or vector
            // distinct from an ordinary letter even beside a modifier.
            ("<mi>ℝ</mi>", "⠈⠆⠠⠗", "⠈⠆⠰⠠⠗"),
            ("<mi>𝐩</mi>", "⠘⠆⠏", "⠘⠆⠰⠏"),
            ("<msup><mi>ℝ</mi><mi>n</mi></msup>", "⠈⠆⠠⠗⠔⠝", "⠈⠆⠠⠗⠰⠔⠝"),
            ("<mi>𝐀</mi><mi>B</mi>", "⠘⠆⠠⠁⠠⠃", "⠘⠆⠠⠁⠠⠃"),
        ]
        for (markup, uncontracted, contracted) in examples {
            let data = Data("<math>\(markup)</math>".utf8)
            XCTAssertEqual(UEBMathTranslator.braille(data, contracted: false), uncontracted, markup)
            XCTAssertEqual(UEBMathTranslator.braille(data, contracted: true), contracted, markup)
        }
    }

    /// Unsupported layouts, unknown symbols, malformed XML, and contractable prose fall back to `nil`.
    func testUnsupportedConstructsReturnNil() {
        let unsupported = [
            "<math><mtable><mtr><mtd><mn>1</mn></mtd></mtr></mtable></math>",
            "<math><menclose><mi>x</mi></menclose></math>",
            "<math><mi>ℵ</mi></math>",
            "<math><mo>⊕</mo></math>",
            "<math><mtext>the quick brown fox</mtext></math>",
            // GTM 1.7.5. Whole words in an expression can require
            // contractions and a different choice of grade 1 indicators.
            "<math><mtext>Proportion</mtext><mo>=</mo><mi>x</mi></math>",
            "<math><mtext>time</mtext><mo>=</mo><mi>t</mi></math>",
            "<math><mn>12x</mn></math>",
            "<math><mn>1 ,2</mn></math>",
            "<math><mn>-1 ,2!</mn></math>",
            "<math><mfrac><mn>1</mn></mfrac></math>",
            "<not-xml",
        ]
        for mathML in unsupported {
            XCTAssertNil(UEBMathTranslator.braille(Data(mathML.utf8), contracted: true), mathML)
            XCTAssertNil(UEBMathTranslator.braille(Data(mathML.utf8), contracted: false), mathML)
        }
    }

    /// An English word in mtext may be a wordsign. An identifier in mi
    /// still represents its letters, and grade 1 forbids contractions.
    func testTextLabelsAndIdentifiers() {
        let word = Data("<math><mtext>as</mtext></math>".utf8)
        let letters = Data("<math><mi>as</mi></math>".utf8)
        XCTAssertNil(UEBMathTranslator.braille(word, contracted: true))
        XCTAssertEqual(UEBMathTranslator.braille(word, contracted: false), "⠁⠎")
        XCTAssertEqual(UEBMathTranslator.braille(letters, contracted: true), "⠁⠎")
    }

    /// A lowercase a–j directly after a digit needs its indicator in both grades (RUEB 5.11.1, 6.5.2).
    func testUncontractedOmitsGrade1IndicatorsExceptNumericAJ() {
        let mathML = Data("<math><mi>y</mi><mo>=</mo><mfrac><mrow><mi>x</mi><mo>+</mo><mn>4</mn><mi>c</mi></mrow><mn>2</mn></mfrac></math>".utf8)
        XCTAssertEqual(UEBMathTranslator.braille(mathML, contracted: false), "⠽⠀⠐⠶⠀⠷⠭⠐⠖⠼⠙⠰⠉⠨⠌⠼⠃⠾")
        XCTAssertEqual(UEBMathTranslator.braille(mathML, contracted: true), "⠰⠽⠀⠐⠶⠀⠰⠷⠭⠐⠖⠼⠙⠰⠉⠨⠌⠼⠃⠾")
    }
}
