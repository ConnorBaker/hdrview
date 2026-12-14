#include "browser_image_comparison.h"
#include <cassert>

struct Image
{
};

int main()
{
    BrowserImageComparison comparison;
    const auto ours = std::make_shared<Image>();
    const auto reference = std::make_shared<Image>();
    const auto next_ours = std::make_shared<Image>();
    const auto next_reference = std::make_shared<Image>();

    auto first = comparison.submit(true);
    auto second = comparison.submit(false);
    comparison.request();
    second(reference);
    assert(!comparison.take_ready_pair()[0]);
    auto unrelated = comparison.submit(true);
    unrelated(std::make_shared<Image>());
    first(ours);
    assert((comparison.take_ready_pair() == BrowserImageComparison::Images{ours, reference}));
    assert(!comparison.take_ready_pair()[0]);

    comparison.clear();
    first = comparison.submit(true);
    second = comparison.submit(false);
    comparison.request();
    first(ours);
    comparison.clear();

    auto new_first = comparison.submit(false);
    auto new_second = comparison.submit(true);
    comparison.request();
    second(reference);
    new_second(next_reference);
    assert(!comparison.take_ready_pair()[0]);
    new_first(next_ours);
    assert((comparison.take_ready_pair() == BrowserImageComparison::Images{next_reference, next_ours}));

    comparison.clear();
    first = comparison.submit(false);
    second = comparison.submit(false);
    second(reference);
    first(ours);
    comparison.request();
    assert((comparison.take_ready_pair() == BrowserImageComparison::Images{ours, reference}));

    first = comparison.submit(true);
    second = comparison.submit(false);
    comparison.request();
    first(nullptr);
    second(reference);
    assert((comparison.take_ready_pair() == BrowserImageComparison::Images{}));
}
