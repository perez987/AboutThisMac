//
//  ViewControllerNetwork.swift
//  About This Mac
//
//  Created by iTGemini on 26.11.2026.
//

import Cocoa
import SwiftUI

class ViewControllerNetwork: NSViewController {

    private var hostingController: NSHostingController<NetworkView>?

    override func loadView() {
        self.view = NSView(frame: NSRect(x: 0, y: 0, width: 480, height: 320))
        self.view.autoresizingMask = [.width, .height]
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        let networkSwiftUIView = NetworkView()
        let hosting = NSHostingController(rootView: networkSwiftUIView)
        self.hostingController = hosting
        self.addChild(hosting)
        hosting.view.frame = self.view.bounds
        hosting.view.autoresizingMask = [.width, .height]
        self.view.addSubview(hosting.view)
    }
}
