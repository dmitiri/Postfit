import SwiftUI

struct WelcomeView: View {
    let start: () -> Void
    var body: some View {
        GeometryReader { geometry in
            ZStack {
                Color(red: 0.15, green: 0.25, blue: 0.33).ignoresSafeArea()
                Image("PackagingParcel0")
                    .resizable().scaledToFit().frame(width: 105)
                    .rotationEffect(.degrees(-15))
                    .position(x: geometry.size.width * 0.2, y: geometry.size.height * 0.18)
                Image("PackagingLettermail0")
                    .resizable().scaledToFit().frame(width: 100)
                    .rotationEffect(.degrees(20))
                    .position(x: geometry.size.width * 0.85, y: geometry.size.height * 0.29)
                Image("PackagingOversized0")
                    .resizable().scaledToFit().frame(width: 95)
                    .rotationEffect(.degrees(-20))
                    .position(x: geometry.size.width * 0.13, y: geometry.size.height * 0.66)
                VStack(spacing: 16) {
                    Spacer()
                    HStack(spacing: 4) {
                        Text("[").foregroundStyle(.cyan)
                        Text("Postfit").foregroundStyle(.white)
                        Text("]").foregroundStyle(.cyan)
                    }.font(.system(size: 58, weight: .bold)).minimumScaleFactor(0.6)
                    Text("Find the Perfect Fit").font(.title3.weight(.semibold))
                    Text("Scan an object, place points yourself, or enter your dimensions.")
                        .font(.subheadline).multilineTextAlignment(.center)
                        .foregroundStyle(.white.opacity(0.8))
                        .padding(.horizontal, 24)
                    Spacer()
                    Button("Get started", action: start)
                        .buttonStyle(DarkActionButtonStyle())
                        .padding(.bottom, 48)
                }.padding(24)
            }
        }
        .foregroundStyle(.white)
        .preferredColorScheme(.dark)
    }
}
