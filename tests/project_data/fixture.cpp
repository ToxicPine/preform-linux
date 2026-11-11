#include "meta_contract.hpp"

extern "C" int preform_test_project_data_contract(QObject *object, const QUrl *url) noexcept {
    try {
        return object && url &&
                       preform::test::writeContract(preform::test::metaContract(object), *url)
                   ? 1
                   : -1;
    } catch (...) {
        return -1;
    }
}
