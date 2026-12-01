$(function () {
    const page = $('body').attr('id');
    const type = page === 'catalog_detail' ? 'intranet' : page === 'opac-detail' ? 'opac' : null;
    if (!type) return;
    const root = $('#' + (type === 'intranet' ? 'bibliodetails' : 'bibliodescriptions'));
    if (!root.length || !root.children('ul').length) return;
    const unapi = $('.unapi-id').first().attr('title');
    const biblionumber = type === 'intranet' ? new URL(location.href).searchParams.get('biblionumber')
        : $('#catalogue_detail_biblio').data('biblionumber') || (unapi && unapi.split(':')[2]);
    if (!biblionumber) return;
    const base = {biblionumber, type, lang: $('html').attr('lang') || 'en'};
    const url = '/api/v1/contrib/subordinateitems/biblionumber/';
    const de = base.lang === 'de-DE';
    const errorText = de ? 'Die Datens\u00e4tze konnten nicht geladen werden.' : 'The records could not be loaded.';

    $.ajax({url, data: {...base, counts_only: 1}, dataType: 'json'}).done(function (summary) {
        ['volumes', 'articles'].forEach(function (subtype) {
            const count = summary.counts[subtype];
            if (!count) return;
            const id = 'subordinate_' + subtype;
            if ($('#' + id).length) return;
            const label = summary.labels[subtype];
            const link = $('<a>', {id: id + '_tab', class: 'nav-link', role: 'tab',
                href: '#' + id, 'data-bs-toggle': 'tab', 'data-bs-target': '#' + id,
                'aria-controls': id, 'aria-selected': 'false'}).text(label + ' (' + count + ')');
            root.children('ul').first().append($('<li>', {class: 'nav-item', role: 'presentation'}).append(link));
            const panel = $('<div>', {id, class: 'tab-pane', role: 'tabpanel', 'aria-labelledby': id + '_tab'});
            const table = $('<table>', {id: id + '_table', class: 'display', style: 'width:100%'});
            const status = $('<div>', {class: 'alert alert-danger', role: 'alert', hidden: true});
            panel.append(status, table);
            root.find('.tab-content').first().append(panel);
            let initialized = false;
            link.on('shown.bs.tab', function () {
                if (initialized) return;
                initialized = true;
                const titles = summary.title || ['Data', 'Volume', 'Year', 'Cover', 'Call number'];
                const names = subtype === 'articles' ? ['title', 'volume'] : ['title', 'volume', 'year', null, 'callnumber'];
                const options = {
                    processing: true, serverSide: true, pageLength: 50,
                    lengthMenu: [10, 25, 50, 100], searchDelay: 350, order: [],
                    columns: names.map((name, i) => ({title: titles[i], orderable: name !== null})),
                    ajax: function (request, callback) {
                        const order = request.order[0];
                        status.prop('hidden', true);
                        $.ajax({url, dataType: 'json', data: {...base, subtype,
                            start: request.start, length: request.length, draw: request.draw,
                            search: request.search.value,
                            sort: order ? names[order.column] : 'default',
                            direction: order ? order.dir : 'desc'}}).done(callback).fail(function () {
                            status.text(errorText).prop('hidden', false);
                            callback({draw: request.draw, recordsTotal: count, recordsFiltered: 0, data: []});
                        });
                    }
                };
                if (summary.datatable_lang) options.language = {url: summary.datatable_lang};
                table.DataTable(options);
            });
        });
    }).fail(function () {
        root.before($('<div>', {class: 'alert alert-danger', role: 'alert'}).text(errorText));
    });
});
