// PROTOTYPE: throwaway, never merge. Made-up audiobook editions of public-domain Books, with drawn 600 px covers.

import SwiftUI
import UIKit

enum PrototypeFakes {
    typealias Card = PrototypeCards.Card

    private struct Entry {
        var title: String
        var author: String
        var narrator: String
        var series = ""
        var hours: Double
        var year: String?
        var genres: [String]
        var hasCover = true
        var text = ""
        /// Not offered until the Book before it in the Series is marked as listened.
        var isLater = false
    }

    static func make() -> (cards: [Card], following: [String: Card], descriptions: [String: String]) {
        var cards: [Card] = []
        var following: [String: Card] = [:]
        var descriptions: [String: String] = [:]
        var before: Card?
        for (index, entry) in entries.enumerated() {
            let card = Card(
                id: "prototype-\(index)", title: entry.title, author: entry.author, narrator: entry.narrator,
                series: entry.series, duration: entry.hours * 3600, year: entry.year, genres: entry.genres,
                isFake: true, hasCover: entry.hasCover)
            descriptions[card.id] = entry.text
            if entry.isLater { following[before?.id ?? ""] = card } else { cards.append(card) }
            before = card
        }
        return (cards, following, descriptions)
    }

    // MARK: Covers

    private static var covers: [String: UIImage] = [:]

    static func cover(_ card: Card) -> UIImage {
        if let made = covers[card.id] { return made }
        let number = Int(card.id.split(separator: "-").last ?? "0") ?? 0
        let hue = (Double(number) * 0.381966).truncatingRemainder(dividingBy: 1)
        let dark = number.isMultiple(of: 3)
        let ground = UIColor(hue: hue, saturation: dark ? 0.7 : 0.45, brightness: dark ? 0.28 : 0.85, alpha: 1)
        let shape = UIColor(
            hue: (hue + 0.12).truncatingRemainder(dividingBy: 1), saturation: 0.65, brightness: dark ? 0.75 : 0.5,
            alpha: 1)
        let ink: UIColor = dark ? .white : .black
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: CGSize(width: 600, height: 600), format: format).image { context in
            ground.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 600, height: 600))
            shape.setFill()
            switch number % 4 {
            case 0: context.cgContext.fillEllipse(in: CGRect(x: 230, y: 250, width: 460, height: 460))
            case 1:
                for row in 0..<5 { context.fill(CGRect(x: 0, y: 340 + row * 54, width: 600, height: 18 + row * 6)) }
            case 2:
                context.cgContext.move(to: CGPoint(x: 0, y: 600))
                context.cgContext.addLine(to: CGPoint(x: 330, y: 260))
                context.cgContext.addLine(to: CGPoint(x: 600, y: 600))
                context.cgContext.fillPath()
            default: context.fill(CGRect(x: 380, y: 0, width: 130, height: 600))
            }
            let size: CGFloat = card.title.count > 34 ? 50 : (card.title.count > 16 ? 62 : 82)
            let serif = UIFontDescriptor.preferredFontDescriptor(withTextStyle: .title1).withDesign(.serif)?
                .withSymbolicTraits(.traitBold)
            let font = serif.map { UIFont(descriptor: $0, size: size) } ?? .boldSystemFont(ofSize: size)
            NSAttributedString(string: card.title, attributes: [.font: font, .foregroundColor: ink])
                .draw(in: CGRect(x: 40, y: 40, width: 520, height: 420))
            NSAttributedString(
                string: card.author.uppercased(),
                attributes: [.font: UIFont.systemFont(ofSize: 26, weight: .semibold), .foregroundColor: ink, .kern: 2]
            )
            .draw(in: CGRect(x: 40, y: 530, width: 520, height: 40))
        }
        covers[card.id] = image
        return image
    }

    // MARK: Books

    private static let entries: [Entry] = [
        Entry(
            title: "The Count of Monte Cristo", author: "Alexandre Dumas", narrator: "Ingrid Solvang", hours: 52.7,
            year: "1846", genres: ["Classics", "Adventure"],
            text: """
                Edmond Dantès is nineteen, about to be made captain and about to be married, when three men who envy \
                him have him locked away in the Château d'If. He spends fourteen years there. An old priest in the \
                next cell teaches him languages, science and patience, and tells him where a fortune is buried.

                What comes out of the sea is no longer Edmond Dantès. Under one borrowed name after another he works \
                his way into Paris society, and into the homes of the men who buried him, to give each exactly what \
                he has earned.

                A long book that never feels long: prison break, treasure hunt, masked ball, poisonings, duels, and \
                underneath it all the question of whether anyone has the right to play Providence.
                """),
        Entry(
            title: "A Princess of Mars", author: "Edgar Rice Burroughs", narrator: "Tobias Falk",
            series: "Barsoom #1", hours: 7.1, year: "1912", genres: ["Science Fiction", "Adventure"],
            text: """
                A Civil War veteran falls asleep in an Arizona cave and wakes on a dying Mars, where the low gravity \
                makes him the strongest man alive and everyone wants him either dead or on their side.
                """),
        Entry(
            title: "The Gods of Mars", author: "Edgar Rice Burroughs", narrator: "Tobias Falk", series: "Barsoom #2",
            hours: 8.4, year: "1913", genres: ["Science Fiction", "Adventure"],
            text: """
                Ten years later John Carter is back on Mars, in the one place no one has ever returned from: the \
                valley the Martians call heaven.
                """, isLater: true),
        Entry(
            title: "The Warlord of Mars", author: "Edgar Rice Burroughs", narrator: "Tobias Falk",
            series: "Barsoom #3", hours: 6.2, year: "1914", genres: ["Science Fiction", "Adventure"],
            text: "The chase runs from the Martian south pole to the north.", isLater: true),
        Entry(
            title: "Three Men in a Boat (To Say Nothing of the Dog)", author: "Jerome K. Jerome",
            narrator: "Marcus Thorne", hours: 6.3, year: "1889", genres: ["Humour"],
            text: """
                Three friends who are sure they're overworked, and a fox terrier who is sure of everything, take a \
                fortnight's rowing holiday up the Thames. There is a tin of pineapple and nothing to open it with.
                """),
        Entry(
            title: "Hunger", author: "Knut Hamsun", narrator: "Aksel Brandt", hours: 6.9, year: "1890",
            genres: ["Fiction", "Norwegian"],
            text: """
                A young writer walks the streets of Kristiania without money, food or, more and more, a firm hold on \
                what is real. He is too proud to be helped and too hungry to write.
                """),
        Entry(
            title: "The Worm Ouroboros", author: "E. R. Eddison", narrator: "Helena Marsh", hours: 20.4, year: "1922",
            genres: ["Fantasy"]),
        Entry(
            title: "The Moonstone", author: "Wilkie Collins", narrator: "Full cast", hours: 19.8, year: "1868",
            genres: ["Mystery", "Classics"],
            text: """
                A yellow diamond, stolen from an Indian shrine and left to a young woman as a birthday present out of \
                spite, is gone by morning. Everyone in the house tells their part of the story, and each of them is \
                hiding something. The first great English detective novel, and still one of the best.
                """),
        Entry(
            title: "The Wreath", author: "Sigrid Undset", narrator: "Marit Lien", series: "Kristin Lavransdatter #1",
            hours: 11.6, year: "1920", genres: ["Historical", "Norwegian"],
            text: """
                Norway in the fourteenth century. Kristin is promised to a decent man and falls in love with another, \
                and gets what she wants. The trilogy is about what that costs.
                """),
        Entry(
            title: "The Time Machine", author: "H. G. Wells", narrator: "Marcus Thorne", hours: 3.4, year: "1895",
            genres: ["Science Fiction"], text: "Dinner guests hear where their host has been: the year 802,701."),
        Entry(
            title: "The Voyage of the Beagle", author: "Charles Darwin", narrator: "Oliver Penn", hours: 23.1,
            year: "1839", genres: ["Science", "Travel", "Nature"], hasCover: false,
            text: """
                Five years around the world at twenty-two: fossils, earthquakes, gauchos, seasickness and finches. \
                Darwin doesn't know yet what he has found, and that is the pleasure of it.
                """),
        Entry(
            title: "The King in Yellow", author: "Robert W. Chambers", narrator: "Helena Marsh", hours: 7.8,
            year: "1895", genres: ["Horror", "Short stories"],
            text: "Everyone who reads the second act of a certain play goes mad. Ten stories, four of them about it."),
        Entry(
            title: "The History of the Decline and Fall of the Roman Empire, Volume 1", author: "Edward Gibbon",
            narrator: "Oliver Penn, Ingrid Solvang", series: "The Decline and Fall #1", hours: 126.2, year: "1776",
            genres: ["History"],
            text: """
                From the good emperors to Constantine, in the best sentences any historian has written, with \
                footnotes that are ruder than the text.
                """),
        Entry(
            title: "Frankenstein; or, The Modern Prometheus", author: "Mary Shelley", narrator: "Marit Lien",
            hours: 8.6, year: "1818", genres: ["Horror", "Classics"],
            text: """
                A student works out how to give life to dead matter, does it, and runs away from what he has made. \
                It follows him. Told from a ship stuck in the Arctic ice, by a man with the same ambition.
                """),
        Entry(
            title: "Walden", author: "Henry David Thoreau", narrator: "Aksel Brandt", hours: 11.9, year: "1854",
            genres: ["Nature", "Essays"], text: "Two years, two months and two days in a small house by a pond."),
        Entry(
            title: "Middlemarch", author: "George Eliot", narrator: "Ingrid Solvang", hours: 35.6, year: "1871",
            genres: ["Classics", "Fiction"],
            text: """
                Dorothea Brooke wants to do some good in the world and marries a scholar to help him with his great \
                work. There is no great work. Around her a whole town marries, borrows, gossips and compromises.
                """),
    ]
}
