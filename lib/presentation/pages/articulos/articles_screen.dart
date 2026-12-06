import 'package:flutter/material.dart';

import '../../../application/commands/ventas/venta_borrador_command_service.dart';
import '../../../core/di/injection.dart';
import '../../../domain/articulos/articulo_listado.dart';
import '../../../domain/categorias/categoria.dart';
import '../../../domain/repositories/categoria_repository.dart';
import '../../../domain/repositories/producto_repository.dart';
import '../../../domain/repositories/sale_draft_repository.dart';
import '../../../domain/ventas/sale_draft.dart';
import '../../widgets/article_search_bar.dart';
import '../gestion_inventario/categorias/category_color_palette.dart';
import 'add_article_to_sale.dart';
import 'article_variant_grid.dart';
import 'models/article_search_item.dart';

class ArticlesScreen extends StatefulWidget {
  const ArticlesScreen({
    this.categoriaRepository,
    this.productoRepository,
    this.onOpenCaja,
    this.saleDraftRepository,
    this.ventaBorradorCommandService,
    super.key,
  });

  final VoidCallback? onOpenCaja;
  final SaleDraftRepository? saleDraftRepository;
  final VentaBorradorCommandService? ventaBorradorCommandService;
  final CategoriaRepository? categoriaRepository;
  final ProductoRepository? productoRepository;

  @override
  State<ArticlesScreen> createState() => _ArticlesScreenState();
}

class _ArticlesScreenState extends State<ArticlesScreen> {
  late final Stream<List<Categoria>> _categories =
      (widget.categoriaRepository ?? getIt<CategoriaRepository>())
          .watchCategorias();
  late final _articles =
      (widget.productoRepository ?? getIt<ProductoRepository>())
          .watchArticulos();
  late final _drafts =
      widget.saleDraftRepository ?? getIt<SaleDraftRepository>();
  late final _draft = _drafts.watchCurrentDraft();
  final Set<String> _expandedCategories = {};
  bool _adding = false;

  Future<void> _add(ArticleSearchItem item) async {
    if (_adding) return;
    setState(() => _adding = true);
    try {
      final added = await addArticleToSale(
        context: context,
        item: item,
        commands:
            widget.ventaBorradorCommandService ??
            getIt<VentaBorradorCommandService>(),
        drafts: _drafts,
      );
      if (mounted && added) ScaffoldMessenger.of(context).hideCurrentSnackBar();
    } catch (error) {
      if (mounted) {
        final message = error is FormatException
            ? error.message
            : error is StateError
            ? error.message.toString()
            : 'No se pudo agregar el artículo. Intenta nuevamente.';
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text(message)));
      }
    } finally {
      if (mounted) setState(() => _adding = false);
    }
  }

  // Selección visual de esta pantalla; no persiste ni genera eventos.
  final Set<String> _selectedCategories = {};

  Map<String, int> _countProducts(List<ArticuloListado> articles) {
    final counts = <String, int>{};
    for (final article in articles) {
      final categoryId = article.categoriaId;
      if (categoryId != null) {
        counts.update(categoryId, (count) => count + 1, ifAbsent: () => 1);
      }
    }
    return counts;
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: StreamBuilder<SaleDraft?>(
        stream: _draft,
        builder: (context, draftSnapshot) {
          final draft = draftSnapshot.hasError ? null : draftSnapshot.data;
          return Column(
            children: [
              ArticleSearchBar(
                productoRepository: widget.productoRepository,
                saleDraftRepository: _drafts,
                ventaBorradorCommandService: widget.ventaBorradorCommandService,
                onOpenCaja: widget.onOpenCaja,
              ),
              if (draftSnapshot.hasError)
                const Padding(
                  padding: EdgeInsets.all(8),
                  child: Text(
                    'No se pudieron cargar las cantidades de la venta.',
                  ),
                ),
              Expanded(
                child: ColoredBox(
                  color: const Color(0xFFE6E6E6),
                  child: StreamBuilder<List<Categoria>>(
                    stream: _categories,
                    builder: (context, categoriesSnapshot) {
                      if (categoriesSnapshot.hasError) {
                        return const Center(
                          child: Text('No se pudieron cargar las categorías.'),
                        );
                      }
                      if (!categoriesSnapshot.hasData) {
                        return const Center(child: CircularProgressIndicator());
                      }
                      final categories = categoriesSnapshot.data!;
                      if (categories.isEmpty) {
                        return const Center(child: Text('No hay categorías.'));
                      }
                      return StreamBuilder<List<ArticuloListado>>(
                        stream: _articles,
                        builder: (context, articlesSnapshot) {
                          if (articlesSnapshot.hasError) {
                            return const Center(
                              child: Text(
                                'No se pudieron cargar los artículos.',
                              ),
                            );
                          }
                          if (!articlesSnapshot.hasData) {
                            return const Center(
                              child: CircularProgressIndicator(),
                            );
                          }
                          final articles = articlesSnapshot.data!;
                          final counts = _countProducts(articles);
                          final variants = <String?, List<ArticleSearchItem>>{};
                          for (final item in ArticleSearchItem.search(
                            articles,
                            '',
                          )) {
                            variants
                                .putIfAbsent(item.article.categoriaId, () => [])
                                .add(item);
                          }
                          return ListView.builder(
                            padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
                            itemCount: categories.length,
                            itemBuilder: (context, index) {
                              final category = categories[index];
                              return Column(
                                key: ValueKey(category.id),
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  _ArticleCategoryCard(
                                    category: category,
                                    productCount: counts[category.id] ?? 0,
                                    expanded: _expandedCategories.contains(
                                      category.id,
                                    ),
                                    onToggle: () => setState(() {
                                      if (!_expandedCategories.add(
                                        category.id,
                                      )) {
                                        _expandedCategories.remove(category.id);
                                      }
                                    }),
                                    selected: _selectedCategories.contains(
                                      category.id,
                                    ),
                                    onChanged: (selected) => setState(() {
                                      if (selected == true) {
                                        _selectedCategories.add(category.id);
                                      } else {
                                        _selectedCategories.remove(category.id);
                                      }
                                    }),
                                  ),
                                  if (_expandedCategories.contains(category.id))
                                    if (variants[category.id]?.isNotEmpty ??
                                        false)
                                      ArticleVariantGrid(
                                        items: variants[category.id]!,
                                        draft: draft,
                                        onSelected: _adding ? null : _add,
                                        embedded: true,
                                      )
                                    else
                                      const Padding(
                                        padding: EdgeInsets.all(16),
                                        child: Text(
                                          'No hay variantes en esta categoría.',
                                        ),
                                      ),
                                ],
                              );
                            },
                          );
                        },
                      );
                    },
                  ),
                ),
              ),
              if (draft != null && draft.items.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: FilledButton(
                    onPressed: _adding ? null : widget.onOpenCaja,
                    style: FilledButton.styleFrom(
                      backgroundColor: Colors.green.shade700,
                    ),
                    child: Text(
                      'Ir a caja (${draft.articleCount} ${draft.articleCount == 1 ? 'artículo' : 'artículos'})',
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

class _ArticleCategoryCard extends StatelessWidget {
  const _ArticleCategoryCard({
    required this.category,
    required this.productCount,
    required this.selected,
    required this.onChanged,
    required this.expanded,
    required this.onToggle,
  });

  final bool expanded;
  final VoidCallback onToggle;
  final Categoria category;
  final int productCount;
  final bool selected;
  final ValueChanged<bool?> onChanged;

  @override
  Widget build(BuildContext context) {
    final primaryColor = Theme.of(context).colorScheme.primary;
    return Card(
      color: Colors.white,
      surfaceTintColor: Colors.white,
      margin: const EdgeInsets.symmetric(vertical: 6),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 16),
        child: Row(
          children: [
            Icon(
              Icons.label,
              color: CategoryColorPalette.resolve(category.color),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                '${category.nombre} ($productCount)',
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                  color: primaryColor,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
            Checkbox(
              value: selected,
              onChanged: onChanged,
              semanticLabel: 'Seleccionar categoría ${category.nombre}',
            ),
            const SizedBox(width: 8),
            IconButton(
              onPressed: onToggle,
              tooltip:
                  '${expanded ? 'Ocultar' : 'Mostrar'} variantes de ${category.nombre}',
              isSelected: expanded,
              icon: Icon(
                expanded ? Icons.arrow_drop_up : Icons.arrow_drop_down,
                color: primaryColor,
                size: 32,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
