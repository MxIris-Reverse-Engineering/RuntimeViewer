import Foundation
import MachOKit

/// An engine's parsed images: its catalog, the three section factories over
/// the catalog's images and the two relationship resolvers over the factories
/// — all built for one way of reading an image, and handed to the engine
/// through the protocols it holds them by.
///
/// The only place the six are put together, so an engine cannot end up with
/// a factory over one catalog and a resolver over another, or with resolvers
/// reading another relationship graph than the factories fill.
struct RuntimeImageIndex: Sendable {
    let catalog: any RuntimeImageCatalog

    let objcSectionFactory: any RuntimeObjCSectionProviding

    let swiftSectionFactory: any RuntimeSwiftSectionProviding

    let cPlusPlusSectionFactory: any RuntimeCPlusPlusSectionProviding

    let relationshipsResolver: any RuntimeRelationshipsResolving

    let typeRelationshipsResolver: any RuntimeTypeRelationshipsResolving

    /// `placeholderImage` stands behind the Swift factory's aggregate indexer,
    /// which parses no image of its own.
    init<Catalog: RuntimeImageCatalog>(catalog: Catalog, placeholderImage: Catalog.MachO) {
        let relationshipGraphStore = RuntimeRelationshipGraphStore()
        let objcSectionFactory = RuntimeObjCSectionFactory<Catalog.Reading>(catalog: catalog, relationshipGraphStore: relationshipGraphStore)
        let swiftSectionFactory = RuntimeSwiftSectionFactory<Catalog.Reading>(catalog: catalog, placeholderImage: placeholderImage, relationshipGraphStore: relationshipGraphStore)
        self.catalog = catalog
        self.objcSectionFactory = objcSectionFactory
        self.swiftSectionFactory = swiftSectionFactory
        self.cPlusPlusSectionFactory = RuntimeCPlusPlusSectionFactory<Catalog.Reading>(catalog: catalog)
        self.relationshipsResolver = RuntimeRelationshipsResolver(
            relationshipGraphStore: relationshipGraphStore,
            objcSectionFactory: objcSectionFactory,
            swiftSectionFactory: swiftSectionFactory,
        )
        self.typeRelationshipsResolver = RuntimeTypeRelationshipsResolver(
            relationshipGraphStore: relationshipGraphStore,
            objcSectionFactory: objcSectionFactory,
            swiftSectionFactory: swiftSectionFactory,
        )
    }

    /// The images dyld loaded into this process.
    static func process() -> RuntimeImageIndex {
        RuntimeImageIndex(catalog: RuntimeProcessImageCatalog(), placeholderImage: .current())
    }
}
